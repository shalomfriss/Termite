import SwiftUI

struct SSHConnectionRow: View {
    let connection: SSHConnection
    let connect: () -> Void
    let edit: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(connection.hostLabel + connection.portLabel)
                        .font(.callout.monospaced())
                        .foregroundStyle(TerminalTheme.cyanMuted)
                        .lineLimit(1)
                }
                Spacer()
                if !connection.identityFile.isEmpty {
                    Label("Custom key", systemImage: "key.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Connect", systemImage: "play.fill", action: connect)
                    .buttonStyle(.airPrimary)
                    .controlSize(.small)
                    .help("Open a new tab and connect via SSH")
                Button("Edit", systemImage: "pencil", action: edit)
                    .buttonStyle(.airSecondary)
                    .controlSize(.small)
                    .help("Edit this connection")
                Spacer()
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                    .buttonStyle(.airDestructive)
                    .controlSize(.small)
                    .help("Delete this connection")
            }
        }
        .padding(.vertical, 6)
    }
}
