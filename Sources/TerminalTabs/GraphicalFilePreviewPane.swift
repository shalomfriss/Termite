import SwiftUI

struct GraphicalFilePreviewPane: View {
    let item: GraphicalFileItem
    let close: () -> Void

    @State private var isAvailable = false
    @State private var errorMessage: String?

    private var fileURL: URL {
        URL(fileURLWithPath: item.path)
    }

    private var isCodeFile: Bool {
        CodePreviewFileDetector.isCodeFile(fileURL)
    }

    private var isImageFile: Bool {
        ImagePreviewFileDetector.isImageFile(fileURL)
    }

    private var headerSymbol: String {
        if isImageFile { return "photo.fill" }
        if isCodeFile { return "chevron.left.forwardslash.chevron.right" }
        return "doc.text.fill"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: headerSymbol)
                    .foregroundStyle(TerminalTheme.cyan)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.callout)
                        .bold()
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Int64(clamping: item.size), format: .byteCount(style: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button("Collapse Preview", systemImage: "chevron.right", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
                    .help("Collapse preview")
            }
            .padding(10)

            Divider()

            Group {
                if let errorMessage {
                    ContentUnavailableView(
                        "Preview Unavailable",
                        systemImage: "eye.slash",
                        description: Text(errorMessage)
                    )
                } else if isAvailable {
                    if isImageFile {
                        ImageFilePreview(url: fileURL)
                            .id(item.path)
                    } else {
                        TextFilePreview(url: fileURL, highlightsSyntax: isCodeFile)
                            .id(item.path)
                    }
                } else {
                    ProgressView("Loading preview…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(TerminalTheme.surface)
        .task(id: item.path) {
            await preparePreview()
        }
    }

    private func preparePreview() async {
        isAvailable = false
        errorMessage = nil
        do {
            try await TerminalSession.ensureUbiquitousItemIsAvailable(
                at: fileURL
            )
            try Task.checkCancellation()
            isAvailable = true
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
