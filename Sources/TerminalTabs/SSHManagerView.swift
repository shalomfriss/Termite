import SwiftUI

struct SSHManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: TerminalStore
    @ObservedObject private var connectionStore: SSHConnectionStore
    @State private var isEditorPresented = false
    @State private var editingConnection: SSHConnection?

    init(store: TerminalStore) {
        self.store = store
        self.connectionStore = store.sshConnections
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("SSH Connections", systemImage: "terminal")
                    .font(.title2)
                    .bold()
                Spacer()
                Button("New Connection", systemImage: "plus") {
                    editingConnection = nil
                    isEditorPresented = true
                }
                .buttonStyle(.airPrimary)
                .help("Save a new SSH connection")
            }
            .padding()

            Divider()

            if connectionStore.connections.isEmpty {
                ContentUnavailableView(
                    "No SSH Connections",
                    systemImage: "terminal",
                    description: Text("Save a connection to quickly SSH into servers, VMs, and remote machines.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(connectionStore.connections) { connection in
                    SSHConnectionRow(
                        connection: connection,
                        connect: { store.connectSSH(to: connection) },
                        edit: {
                            editingConnection = connection
                            isEditorPresented = true
                        },
                        delete: { connectionStore.delete(connection.id) }
                    )
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Text("Connecting opens a new tab and runs the ssh command.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close", action: dismiss.callAsFunction)
                    .buttonStyle(.airSecondary)
                    .keyboardShortcut(.cancelAction)
                    .help("Close SSH Connections")
            }
            .padding()
        }
        .frame(minWidth: 540, minHeight: 440)
        .background(TerminalTheme.backdrop)
        .sheet(isPresented: $isEditorPresented) {
            SSHConnectionEditor(connection: editingConnection) { connection in
                if editingConnection != nil {
                    connectionStore.update(connection)
                } else {
                    connectionStore.add(connection)
                }
            }
        }
    }
}
