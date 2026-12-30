import SwiftUI

struct SSHButton: View {
    @ObservedObject var store: TerminalStore

    var body: some View {
        Button("SSH Connections", systemImage: "terminal") {
            store.isSSHManagerVisible = true
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.toolbarIcon)
        .help("SSH Connections")
    }
}
