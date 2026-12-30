import AppKit
import SwiftUI

struct SSHConnectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var alias: String
    @State private var host: String
    @State private var username: String
    @State private var port: String
    @State private var identityFile: String
    @State private var errorMessage: String?

    let isEditing: Bool
    let save: (SSHConnection) -> Void

    private let existingID: UUID

    init(connection: SSHConnection?, save: @escaping (SSHConnection) -> Void) {
        let c = connection ?? SSHConnection()
        existingID = c.id
        isEditing = connection != nil
        self.save = save
        _alias = State(initialValue: c.alias)
        _host = State(initialValue: c.host)
        _username = State(initialValue: c.username)
        _port = State(initialValue: c.port == 22 ? "" : "\(c.port)")
        _identityFile = State(initialValue: c.identityFile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(isEditing ? "Edit Connection" : "New SSH Connection", systemImage: "terminal")
                .font(.title2)
                .bold()
                .foregroundStyle(TerminalTheme.text)
                .padding()

            Divider()

            Form {
                LabeledContent("Alias") {
                    TextField("My Server (optional)", text: $alias)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 260)
                }

                LabeledContent("Host") {
                    TextField("192.168.1.1 or example.com", text: $host)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 260)
                }

                LabeledContent("Username") {
                    TextField("user (blank uses current user)", text: $username)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 260)
                }

                LabeledContent("Port") {
                    TextField("22", text: $port)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 80)
                        .frame(maxWidth: 80)
                }

                LabeledContent("Identity File") {
                    HStack {
                        TextField("~/.ssh/id_rsa (optional)", text: $identityFile)
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 220)
                        Button("Browse…") { browseForIdentityFile() }
                            .buttonStyle(.airSecondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(TerminalTheme.danger)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel", action: dismiss.callAsFunction)
                    .buttonStyle(.airSecondary)
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save" : "Add Connection", action: submit)
                    .buttonStyle(.airPrimary)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(minWidth: 480, minHeight: 360)
        .background(TerminalTheme.backdrop)
    }

    private func browseForIdentityFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose SSH Identity File"
        panel.prompt = "Select"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/.ssh")
        Task { @MainActor in
            guard await panel.begin() == .OK, let url = panel.url else { return }
            identityFile = url.path
        }
    }

    private func submit() {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            errorMessage = "Host is required."
            return
        }
        let parsedPort: Int
        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPort.isEmpty {
            parsedPort = 22
        } else if let p = Int(trimmedPort), p > 0, p <= 65535 {
            parsedPort = p
        } else {
            errorMessage = "Port must be a number between 1 and 65535."
            return
        }
        var connection = SSHConnection()
        connection.id = existingID
        connection.alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        connection.host = trimmedHost
        connection.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        connection.port = parsedPort
        connection.identityFile = identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = nil
        save(connection)
        dismiss()
    }
}
