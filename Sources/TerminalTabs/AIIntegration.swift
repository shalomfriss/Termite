import Foundation
import Security

enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI
    case anthropic

    var id: String { rawValue }
    var title: String { self == .openAI ? "ChatGPT" : "Claude" }
    var keyAccount: String { self == .openAI ? "openai-api-key" : "anthropic-api-key" }
}

enum AIConnectionMode: String, CaseIterable, Sendable {
    case signIn
    case apiKey

    var title: String {
        switch self {
        case .signIn: "Sign in"
        case .apiKey: "API key"
        }
    }
}

/// A single command the agent ran in the session on the user's behalf, shown as
/// its own bubble in the conversation so the user can see exactly what executed
/// and what it produced — the Warp-style transparent command loop.
struct AgentCommandRecord: Equatable, Sendable {
    let command: String
    var output: String
    var isRunning: Bool
    var exitCode: Int32?
}

struct AIChatMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable { case user, assistant }
    let id: UUID
    let role: Role
    let text: String
    let attachments: [AIInputAttachment]
    /// When non-nil this message represents an agent-run command rather than
    /// ordinary chat text, and is rendered as a command/result bubble.
    var command: AgentCommandRecord?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        attachments: [AIInputAttachment] = [],
        command: AgentCommandRecord? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.attachments = attachments
        self.command = command
    }

    var requestContent: String {
        guard !attachments.isEmpty else { return text }
        let parts = ([text].filter { !$0.isEmpty } + attachments.map(\.promptContent))
        return parts.joined(separator: "\n\n")
    }
}

enum KeychainStore {
    private static let service = "com.terminaltabs.ai"

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, account: String) throws {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class AISettings: ObservableObject {
    private static let providerKey = "aiProvider"
    private static let openAIModelKey = "openAIModel"
    private static let anthropicModelKey = "anthropicModel"
    private static let openAIModeKey = "openAIConnectionMode"
    private static let anthropicModeKey = "anthropicConnectionMode"

    @Published var provider: AIProvider {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: Self.providerKey) }
    }
    @Published var openAIModel: String {
        didSet { UserDefaults.standard.set(openAIModel, forKey: Self.openAIModelKey) }
    }
    @Published var anthropicModel: String {
        didSet { UserDefaults.standard.set(anthropicModel, forKey: Self.anthropicModelKey) }
    }
    @Published private(set) var openAIConnected = false
    @Published private(set) var anthropicConnected = false
    @Published var openAIConnectionMode: AIConnectionMode {
        didSet { UserDefaults.standard.set(openAIConnectionMode.rawValue, forKey: Self.openAIModeKey) }
    }
    @Published var anthropicConnectionMode: AIConnectionMode {
        didSet { UserDefaults.standard.set(anthropicConnectionMode.rawValue, forKey: Self.anthropicModeKey) }
    }
    @Published private(set) var openAILoggedIn = false
    @Published private(set) var anthropicLoggedIn = false
    @Published var loginStatusMessage: String?

    init() {
        provider = AIProvider(rawValue: UserDefaults.standard.string(forKey: Self.providerKey) ?? "") ?? .openAI
        // Migrate invalid legacy defaults that were saved before the model-name fix.
        let savedOpenAI = UserDefaults.standard.string(forKey: Self.openAIModelKey)
        openAIModel = (savedOpenAI == nil || savedOpenAI == "chat-latest") ? "gpt-4o-mini" : savedOpenAI!
        let savedAnthropic = UserDefaults.standard.string(forKey: Self.anthropicModelKey)
        anthropicModel = (savedAnthropic == nil || savedAnthropic == "claude-sonnet-5") ? "claude-sonnet-4-6" : savedAnthropic!
        openAIConnectionMode = AIConnectionMode(
            rawValue: UserDefaults.standard.string(forKey: Self.openAIModeKey) ?? ""
        ) ?? .signIn
        anthropicConnectionMode = AIConnectionMode(
            rawValue: UserDefaults.standard.string(forKey: Self.anthropicModeKey) ?? ""
        ) ?? .signIn
        refreshConnectionState()
        Task { await refreshLoginStatus() }
    }

    var selectedModel: String { provider == .openAI ? openAIModel : anthropicModel }

    func connectionMode(for provider: AIProvider) -> AIConnectionMode {
        provider == .openAI ? openAIConnectionMode : anthropicConnectionMode
    }

    func isLoggedIn(to provider: AIProvider) -> Bool {
        provider == .openAI ? openAILoggedIn : anthropicLoggedIn
    }

    func apiKey(for provider: AIProvider) -> String? {
        KeychainStore.read(account: provider.keyAccount)
    }

    func connect(_ provider: AIProvider, apiKey: String) throws {
        let cleaned = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try KeychainStore.save(cleaned, account: provider.keyAccount)
        refreshConnectionState()
    }

    func disconnect(_ provider: AIProvider) {
        KeychainStore.delete(account: provider.keyAccount)
        refreshConnectionState()
    }

    func startLogin(_ provider: AIProvider) {
        loginStatusMessage = "Opening \(provider.title) sign-in…"
        Task {
            do {
                try await CLIRunner.shared.startLogin(provider)
                loginStatusMessage = "Complete sign-in in your browser, then click Refresh."
            } catch {
                loginStatusMessage = error.localizedDescription
            }
        }
    }

    func refreshLoginStatus() async {
        // CLIRunner is an actor, so these checks are serialized either way. Update each
        // provider as soon as its own CLI responds instead of waiting for both clients.
        anthropicLoggedIn = await CLIRunner.shared.isLoggedIn(.anthropic)
        openAILoggedIn = await CLIRunner.shared.isLoggedIn(.openAI)
    }

    private func refreshConnectionState() {
        openAIConnected = KeychainStore.read(account: AIProvider.openAI.keyAccount) != nil
        anthropicConnected = KeychainStore.read(account: AIProvider.anthropic.keyAccount) != nil
    }
}

enum AIClient {
    /// Executes a shell command on the user's behalf and returns its combined
    /// output. Supplied by the session so the agent runs commands in the real
    /// working directory.
    typealias CommandRunner = @Sendable (String) async -> String

    /// Hard cap on how many commands the agent may run in a single turn before
    /// it must produce a final answer. Keeps a misbehaving loop bounded.
    private static let maxAgentIterations = 12

    static func send(
        provider: AIProvider,
        connectionMode: AIConnectionMode,
        model: String,
        apiKey: String,
        messages: [AIChatMessage],
        workingDirectory: String,
        systemPrompt: String = "",
        runCommand: CommandRunner? = nil
    ) async throws -> String {
        if connectionMode == .signIn {
            return try await CLIRunner.shared.ask(
                provider,
                messages: messages,
                workingDirectory: workingDirectory,
                systemPrompt: systemPrompt
            )
        }
        switch provider {
        case .openAI:
            if let runCommand {
                return try await sendOpenAIAgentic(
                    model: model, apiKey: apiKey, messages: messages,
                    systemPrompt: systemPrompt, runCommand: runCommand
                )
            }
            return try await sendOpenAI(model: model, apiKey: apiKey,
                                        messages: messages, systemPrompt: systemPrompt)
        case .anthropic:
            if let runCommand {
                return try await sendAnthropicAgentic(
                    model: model, apiKey: apiKey, messages: messages,
                    systemPrompt: systemPrompt, runCommand: runCommand
                )
            }
            return try await sendAnthropic(model: model, apiKey: apiKey,
                                           messages: messages, systemPrompt: systemPrompt)
        }
    }

    /// Shared JSON Schema describing the single `run_command` tool exposed to
    /// the model in agent mode.
    private static let runCommandDescription = """
    Run a shell command in the user's current terminal working directory and \
    return its combined stdout and stderr plus the exit code. Use this to \
    inspect the environment, reproduce the user's problem, and verify a fix \
    before explaining it. Prefer read-only diagnostics; only make changes the \
    user has asked for.
    """

    private static func sendOpenAI(
        model: String, apiKey: String,
        messages: [AIChatMessage], systemPrompt: String
    ) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": model,
            "input": messages.map { ["role": $0.role.rawValue, "content": $0.requestContent] },
        ]
        if !systemPrompt.isEmpty { body["instructions"] = systemPrompt }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await perform(request)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let output = root?["output"] as? [[String: Any]] ?? []
        let text = output.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw AIError.invalidResponse }
        return text
    }

    private static func sendAnthropic(
        model: String, apiKey: String,
        messages: [AIChatMessage], systemPrompt: String
    ) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "messages": messages.map { ["role": $0.role.rawValue, "content": $0.requestContent] },
        ]
        if !systemPrompt.isEmpty { body["system"] = systemPrompt }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await perform(request)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let content = root?["content"] as? [[String: Any]] ?? []
        let text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw AIError.invalidResponse }
        return text
    }

    // MARK: - Agentic (tool-use) loops

    private static func anthropicRequest(apiKey: String, body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func sendAnthropicAgentic(
        model: String, apiKey: String,
        messages: [AIChatMessage], systemPrompt: String,
        runCommand: CommandRunner
    ) async throws -> String {
        var conversation: [[String: Any]] = messages.map {
            ["role": $0.role.rawValue, "content": $0.requestContent]
        }
        let tools: [[String: Any]] = [[
            "name": "run_command",
            "description": runCommandDescription,
            "input_schema": [
                "type": "object",
                "properties": [
                    "command": [
                        "type": "string",
                        "description": "The shell command to execute.",
                    ],
                ],
                "required": ["command"],
            ],
        ]]

        var finalText = ""
        for _ in 0..<maxAgentIterations {
            try Task.checkCancellation()
            var body: [String: Any] = [
                "model": model,
                "max_tokens": 4096,
                "messages": conversation,
                "tools": tools,
            ]
            if !systemPrompt.isEmpty { body["system"] = systemPrompt }
            let data = try await perform(anthropicRequest(apiKey: apiKey, body: body))
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let content = root?["content"] as? [[String: Any]] ?? []
            let stopReason = root?["stop_reason"] as? String

            let text = content
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
            if !text.isEmpty {
                finalText += finalText.isEmpty ? text : "\n\n" + text
            }

            guard stopReason == "tool_use" else { break }

            // Echo the assistant turn (text + tool_use blocks) verbatim so the
            // next request carries the exact tool_use ids the API expects.
            conversation.append(["role": "assistant", "content": content])
            var toolResults: [[String: Any]] = []
            for block in content where block["type"] as? String == "tool_use" {
                try Task.checkCancellation()
                let id = block["id"] as? String ?? ""
                let input = block["input"] as? [String: Any] ?? [:]
                let command = (input["command"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let output = command.isEmpty
                    ? "No command provided."
                    : await runCommand(command)
                toolResults.append([
                    "type": "tool_result",
                    "tool_use_id": id,
                    "content": output,
                ])
            }
            conversation.append(["role": "user", "content": toolResults])
        }

        guard !finalText.isEmpty else { throw AIError.invalidResponse }
        return finalText
    }

    private static func sendOpenAIAgentic(
        model: String, apiKey: String,
        messages: [AIChatMessage], systemPrompt: String,
        runCommand: CommandRunner
    ) async throws -> String {
        var input: [[String: Any]] = messages.map {
            ["role": $0.role.rawValue, "content": $0.requestContent]
        }
        let tools: [[String: Any]] = [[
            "type": "function",
            "name": "run_command",
            "description": runCommandDescription,
            "parameters": [
                "type": "object",
                "properties": [
                    "command": [
                        "type": "string",
                        "description": "The shell command to execute.",
                    ],
                ],
                "required": ["command"],
            ],
        ]]

        var finalText = ""
        for _ in 0..<maxAgentIterations {
            try Task.checkCancellation()
            var body: [String: Any] = [
                "model": model,
                "input": input,
                "tools": tools,
            ]
            if !systemPrompt.isEmpty { body["instructions"] = systemPrompt }
            var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data = try await perform(request)
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let output = root?["output"] as? [[String: Any]] ?? []

            let text = output
                .filter { $0["type"] as? String == "message" }
                .flatMap { $0["content"] as? [[String: Any]] ?? [] }
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
            if !text.isEmpty {
                finalText += finalText.isEmpty ? text : "\n\n" + text
            }

            let calls = output.filter { $0["type"] as? String == "function_call" }
            guard !calls.isEmpty else { break }

            // Carry the model's function_call items forward, then append each
            // result so the next request can resolve the open calls.
            input.append(contentsOf: output)
            for call in calls {
                try Task.checkCancellation()
                let callID = call["call_id"] as? String ?? ""
                let arguments = call["arguments"] as? String ?? "{}"
                let parsed = (try? JSONSerialization.jsonObject(
                    with: Data(arguments.utf8)
                )) as? [String: Any]
                let command = ((parsed?["command"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let result = command.isEmpty
                    ? "No command provided."
                    : await runCommand(command)
                input.append([
                    "type": "function_call_output",
                    "call_id": callID,
                    "output": result,
                ])
            }
        }

        guard !finalText.isEmpty else { throw AIError.invalidResponse }
        return finalText
    }

    private static func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let error = root?["error"] as? [String: Any]
            throw AIError.api(error?["message"] as? String ?? "Request failed with status \(http.statusCode).")
        }
        return data
    }
}

actor CLIRunner {
    static let shared = CLIRunner()
    private var loginProcesses: [AIProvider: Process] = [:]

    func startLogin(_ provider: AIProvider) async throws {
        guard let executable = executable(for: provider) else {
            throw AIError.api("Install the official \(provider == .openAI ? "Codex" : "Claude Code") CLI first.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = provider == .openAI ? ["login"] : ["auth", "login"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        loginProcesses[provider] = process
        try await Task.sleep(for: .milliseconds(350))
        if !process.isRunning && process.terminationStatus != 0 {
            let detail = String(
                decoding: output.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            throw AIError.api(detail.isEmpty ? "The login command failed to start." : detail)
        }
    }

    func isLoggedIn(_ provider: AIProvider) -> Bool {
        guard let executable = executable(for: provider) else { return false }
        let result = run(executable, arguments: provider == .openAI
            ? ["login", "status"]
            : ["auth", "status"])
        guard result.status == 0 else { return false }
        let lower = result.output.lowercased()
        return lower.contains("logged in") || lower.contains("\"loggedin\": true")
    }

    func ask(
        _ provider: AIProvider,
        messages: [AIChatMessage],
        workingDirectory: String,
        systemPrompt: String = ""
    ) throws -> String {
        guard let executable = executable(for: provider) else {
            throw AIError.api("Install the official \(provider == .openAI ? "Codex" : "Claude Code") CLI first.")
        }
        let transcript = messages.map { message in
            "\(message.role == .user ? "User" : "Assistant"): \(message.requestContent)"
        }.joined(separator: "\n\n")
        let header = systemPrompt.isEmpty
            ? "Answer the final user question. Use attached terminal context when present."
            : systemPrompt
        let prompt = header + "\n\n" + transcript
        let arguments: [String]
        let stdinInput: String?
        if provider == .openAI {
            // Codex CLI 0.144+ reads the task from stdin rather than a positional
            // argument. Pass flags only; write the prompt to the process's stdin
            // so it can be read non-interactively.
            arguments = ["exec", "--sandbox", "read-only", "--skip-git-repo-check"]
            stdinInput = prompt
        } else {
            arguments = ["-p", prompt, "--output-format", "text", "--permission-mode", "plan", "--max-turns", "10"]
            stdinInput = nil
        }
        let result = run(executable, arguments: arguments, stdinString: stdinInput, workingDirectory: workingDirectory)
        guard result.status == 0 else {
            let raw = result.error.isEmpty ? "" : result.error
            throw AIError.api(Self.diagnose(cliError: raw, provider: provider))
        }
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { throw AIError.invalidResponse }
        return output
    }

    /// Translates raw CLI stderr into a human-readable, actionable message.
    private static func diagnose(cliError raw: String, provider: AIProvider) -> String {
        // Codex models cache contains a variant (e.g. "audio") the installed
        // version doesn't recognise. Deleting the cache file forces a refresh.
        if raw.contains("failed to load models cache") || raw.contains("unknown variant") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return """
            Codex models cache is outdated (contains an unrecognised model type).

            Fix — delete the cache and retry:
              rm \(home)/.codex/models_cache.json

            Or switch to API key mode in Settings.
            """
        }
        // Claude CLI: max-turns exhausted before a final answer was produced.
        if raw.contains("Reached max turns") {
            return "Claude CLI hit its turn limit before finishing. Try again, or switch to API key mode in Settings."
        }
        return raw.isEmpty ? "The \(provider.title) CLI request failed." : raw
    }

    private func executable(for provider: AIProvider) -> String? {
        let name = provider == .openAI ? "codex" : "claude"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "\(home)/.bun/bin/\(name)",          // bun global install
            "\(home)/.local/bin/\(name)",
            "\(home)/.npm-global/bin/\(name)",
            "\(home)/.volta/bin/\(name)",
            "\(home)/.pnpm/\(name)",
        ]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return found
        }
        // The app process inherits a restricted PATH (no ~/.bun/bin, ~/.nvm, etc.) so
        // plain `which` won't find user-installed CLIs. Use the login shell instead so
        // it sources the user's profile and sees their full PATH.
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let result = run(shell, arguments: ["-lc", "which \(name) 2>/dev/null"])
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    private func run(
        _ executable: String,
        arguments: [String],
        stdinString: String? = nil,
        workingDirectory: String? = nil
    ) -> (status: Int32, output: String, error: String) {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdoutPipe
        // Keep stderr separate so CLI banners/status lines don't mix with the response.
        process.standardError = stderrPipe
        if let workingDirectory, FileManager.default.fileExists(atPath: workingDirectory) {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        }
        let stdinPipe: Pipe?
        if stdinString != nil {
            let p = Pipe()
            process.standardInput = p
            stdinPipe = p
        } else {
            process.standardInput = FileHandle.nullDevice
            stdinPipe = nil
        }
        do { try process.run() } catch { return (-1, "", error.localizedDescription) }
        // Write prompt to stdin and close the write end so the CLI sees EOF.
        if let p = stdinPipe, let data = stdinString.map({ Data($0.utf8) }) {
            p.fileHandleForWriting.write(data)
            p.fileHandleForWriting.closeFile()
        }
        // Read stdout and stderr concurrently to avoid pipe-buffer deadlock.
        // Use a reference-type holder so the DispatchQueue closure doesn't
        // mutate a captured var (which Swift 6 strict concurrency rejects).
        final class DataHolder: @unchecked Sendable { var value = Data() }
        let stdoutHolder = DataHolder()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            stdoutHolder.value = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        group.wait() // happens-before: stdoutHolder.value is safe to read after this
        let output = String(decoding: stdoutHolder.value, as: UTF8.self)
        let errOutput = String(decoding: stderrData, as: UTF8.self)
        if process.terminationStatus == 0 {
            return (0, output, "")
        }
        // On failure, combine stderr (banner/error) with stdout if both have content.
        let errorDetail = [errOutput, output]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return (process.terminationStatus, output, errorDetail)
    }
}

enum AIError: LocalizedError {
    case invalidResponse
    case api(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "The provider returned an unreadable response."
        case .api(let message): message
        }
    }
}
