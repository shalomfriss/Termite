import Foundation

struct SSHConnection: Identifiable, Codable, Equatable {
    var id = UUID()
    var alias: String = ""
    var host: String = ""
    var username: String = ""
    var port: Int = 22
    var identityFile: String = ""

    var displayName: String {
        alias.isEmpty ? hostLabel : alias
    }

    var hostLabel: String {
        username.isEmpty ? host : "\(username)@\(host)"
    }

    var portLabel: String {
        port == 22 ? "" : ":\(port)"
    }

    var sshCommand: String {
        var args = ["ssh"]
        if port != 22 {
            args += ["-p", "\(port)"]
        }
        if !identityFile.isEmpty {
            let raw = identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
            let expanded = raw.hasPrefix("~")
                ? (NSHomeDirectory() + raw.dropFirst())
                : raw
            args += ["-i", shellQuoted(expanded)]
        }
        args.append(username.isEmpty ? host : "\(username)@\(host)")
        return args.joined(separator: " ")
    }

    private func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

@MainActor
final class SSHConnectionStore: ObservableObject {
    @Published private(set) var connections: [SSHConnection]

    private let storageKey = "sshConnections"

    init() {
        connections = Self.load()
    }

    func add(_ connection: SSHConnection) {
        connections.append(connection)
        persist()
    }

    func update(_ connection: SSHConnection) {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else { return }
        connections[index] = connection
        persist()
    }

    func delete(_ id: UUID) {
        connections.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(connections) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private static func load() -> [SSHConnection] {
        guard let data = UserDefaults.standard.data(forKey: "sshConnections"),
              let decoded = try? JSONDecoder().decode([SSHConnection].self, from: data)
        else { return [] }
        return decoded
    }
}
