import SwiftUI

struct TerminalSurface: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var store: TerminalStore
    let openDirectoryInNewTab: (URL) -> Void

    @State private var graphicalPreviewWidth = GraphicalPreviewSizing.defaultWidth
    @State private var isGraphicalPreviewPresented = false
    @State private var isGraphicalPreviewFullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ZStack(alignment: .trailing) {
                    TerminalCanvas(
                        session: session,
                        openDirectoryInNewTab: openDirectoryInNewTab
                    )
                    .id(session.id)

                    if store.graphicalMode,
                       isGraphicalPreviewPresented,
                       let item = session.graphicalPreviewItem {
                        if isGraphicalPreviewFullScreen {
                            // Full-screen editing: the preview covers the whole
                            // window at full opacity so it reads like an editor.
                            GraphicalFilePreviewPane(
                                item: item,
                                isFullScreen: true,
                                toggleFullScreen: toggleGraphicalPreviewFullScreen,
                                minimize: collapseGraphicalPreview
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(TerminalTheme.surface)
                            .transition(.opacity)
                        } else {
                            GraphicalPreviewContainer(
                                width: $graphicalPreviewWidth,
                                containerWidth: geometry.size.width,
                                item: item,
                                toggleFullScreen: toggleGraphicalPreviewFullScreen,
                                minimize: collapseGraphicalPreview
                            )
                            .opacity(store.graphicalPreviewOpacity)
                            .shadow(color: .black.opacity(0.32), radius: 16, x: -6)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    if store.graphicalMode,
                       !isGraphicalPreviewPresented,
                       let item = session.graphicalPreviewItem {
                        GraphicalPreviewDisclosureButton(item: item) {
                            withAnimation(.smooth(duration: 0.2)) {
                                isGraphicalPreviewPresented = true
                            }
                        }
                    }
                }
                .animation(.smooth(duration: 0.2), value: isGraphicalPreviewPresented)
                .animation(.smooth(duration: 0.2), value: isGraphicalPreviewFullScreen)
            }

            statusBar
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(TerminalTheme.border, lineWidth: 1)
        }
        .onChange(of: store.graphicalMode) { _, isEnabled in
            if !isEnabled {
                isGraphicalPreviewPresented = false
                isGraphicalPreviewFullScreen = false
                session.sendUserInput(Data("clear && ls\n".utf8))
            }
        }
        .onChange(of: isGraphicalPreviewPresented) { _, presented in
            guard !presented else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(260))
                await session.showCurrentDirectoryGraphically()
            }
        }
    }

    private func collapseGraphicalPreview() {
        withAnimation(.smooth(duration: 0.2)) {
            isGraphicalPreviewPresented = false
            isGraphicalPreviewFullScreen = false
            // Clear the selected item so the whole side panel — including the
            // reopen chip — disappears, rather than collapsing to the chip.
            session.setGraphicalPreviewItem(nil)
        }
    }

    private func toggleGraphicalPreviewFullScreen() {
        withAnimation(.smooth(duration: 0.2)) {
            isGraphicalPreviewFullScreen.toggle()
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if session.isInRemoteSession {
                sshStatusBadge
            }

            if let notice = session.sshDisconnectNotice {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(notice)
                }
                .foregroundStyle(.orange)
            }

            // The working directory is shown in the top toolbar; don't duplicate
            // it here. Keep the bottom bar for block bookmarks and repo tools.
            Spacer(minLength: 12)

            TerminalBookmarksMenu(session: session)

            if session.repositoryContext != nil || session.gitBranch != nil {
                RepositoryContextButton(session: session)
            }
        }
        .font(.caption.monospaced())
        .foregroundStyle(TerminalTheme.mutedText)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(TerminalTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(TerminalTheme.border)
                .frame(height: 1)
        }
    }

    private var sshStatusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(.green)
                .frame(width: 6, height: 6)
            Text(session.sshConnectionHost ?? "SSH")
                .foregroundStyle(TerminalTheme.cyanMuted)
            Button {
                session.forceSSHDisconnect()
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red.opacity(0.7))
            .help("Force-disconnect SSH (sends ⏎~.)")
        }
    }
}
