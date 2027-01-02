import SwiftUI

struct GraphicalModeToolbar: View {
    @ObservedObject var session: TerminalSession
    @Binding var isEnabled: Bool
    @Binding var viewMode: GraphicalViewMode
    @Binding var showsHiddenFiles: Bool
    @Binding var sortOption: GraphicalSortOption
    @Binding var groupOption: GraphicalGroupOption
    @Binding var sortDirection: GraphicalSortDirection
    @Binding var foldersFirst: Bool
    @State private var isNewFolderPopoverPresented = false
    @State private var isToggleHovering = false
    @State private var isSortMenuHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $isEnabled) {
                Label("Graphical", systemImage: "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold))
            }
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .foregroundStyle(isEnabled ? TerminalTheme.canvas : TerminalTheme.text)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(
                isEnabled
                    ? TerminalTheme.cyan
                    : (isToggleHovering ? TerminalTheme.hoverFill : TerminalTheme.subtleFill),
                in: .rect(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isEnabled ? TerminalTheme.cyan.opacity(0.6) : TerminalTheme.border, lineWidth: 1)
            }
            .contentShape(.rect)
            .onHover { isToggleHovering = $0 }
            .animation(.easeOut(duration: 0.10), value: isToggleHovering)
            .help(isEnabled ? "Turn off graphical mode" : "Browse directories graphically")

            Button("Home", systemImage: "house") {
                session.goHome()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.toolbarIcon)
            .help("Go to your home directory and clear the screen")

            Button("Toggle AI chat", systemImage: "sparkles") {
                session.isAIChatVisible.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.toolbarIcon)
            .help(session.isAIChatVisible ? "Hide the AI panel" : "Show the AI panel")

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(width: 1, height: 16)

            Image(systemName: "folder.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(TerminalTheme.cyan)

            // Single-line directory: name in cyan, parent path muted
            HStack(spacing: 4) {
                Text(directoryName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TerminalTheme.cyan)
                    .lineLimit(1)
                Text(directorySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(TerminalTheme.mutedText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(session.workingDirectory)

            Spacer(minLength: 8)

            if isEnabled {
                if let count = session.graphicalItemCount {
                    Text("^[\(count) item](inflect: true)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(TerminalTheme.mutedText)
                }

                if session.isGraphicalNavigationInProgress {
                    ProgressView()
                        .controlSize(.mini)
                        .help("Opening folder…")
                }

                Button("New folder", systemImage: "folder.badge.plus") {
                    isNewFolderPopoverPresented = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.toolbarIcon)
                .disabled(session.isGraphicalNavigationInProgress)
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .help("New folder (Shift-Command-N)")
                .popover(isPresented: $isNewFolderPopoverPresented, arrowEdge: .bottom) {
                    NewFolderPopover(suggestedName: session.suggestedGraphicalFolderName) { name in
                        try session.createGraphicalFolder(named: name)
                    }
                }

                Menu {
                    Picker("Sort By", selection: $sortOption) {
                        ForEach(GraphicalSortOption.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    Picker("Group By", selection: $groupOption) {
                        ForEach(GraphicalGroupOption.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    Divider()
                    Picker("Direction", selection: $sortDirection) {
                        ForEach(GraphicalSortDirection.allCases) { direction in
                            Label(direction.title, systemImage: direction.systemImage)
                                .tag(direction)
                        }
                    }
                    Toggle("Keep Folders on Top", isOn: $foldersFirst)
                } label: {
                    Image(systemName: "square.grid.3x3.square")
                        .font(.system(size: 12))
                        .foregroundStyle(isSortMenuHovering ? TerminalTheme.text : TerminalTheme.cyanMuted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 22, height: 22)
                .fixedSize()
                .background(
                    isSortMenuHovering ? .white.opacity(0.08) : .white.opacity(0.04),
                    in: .rect(cornerRadius: 5)
                )
                .onHover { isSortMenuHovering = $0 }
                .animation(.easeOut(duration: 0.10), value: isSortMenuHovering)
                .help("Arrange and group items")

                Toggle("Show hidden files", isOn: $showsHiddenFiles)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(TerminalTheme.mutedText)
                    .fixedSize()
                    .help("Show files and folders whose names begin with a period")

                GraphicalViewPicker(selection: $viewMode)
            }
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 34)
        .background(TerminalTheme.surface, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(TerminalTheme.border, lineWidth: 1)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: isEnabled)
        .alert(item: $session.graphicalOperationIssue) { issue in
            Alert(
                title: Text(issue.title),
                message: Text(issue.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    private var directoryName: String {
        let name = URL(fileURLWithPath: session.workingDirectory, isDirectory: true).lastPathComponent
        return name.isEmpty ? "/" : name
    }

    private var directorySubtitle: String {
        let parent = URL(fileURLWithPath: session.workingDirectory, isDirectory: true)
            .deletingLastPathComponent().path
        return parent.isEmpty ? "/" : parent
    }
}
