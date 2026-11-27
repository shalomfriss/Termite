import AppKit
import SwiftUI

struct ImageFilePreview: View {
    let url: URL

    @State private var image: NSImage?
    @State private var pixelSize: CGSize?
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let errorMessage {
                ContentUnavailableView(
                    "Image Preview Unavailable",
                    systemImage: "photo.badge.exclamationmark",
                    description: Text(errorMessage)
                )
            } else if let image {
                VStack(spacing: 0) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(12)
                    }
                    .background(checkerboard)

                    if let pixelSize {
                        Divider()
                        HStack(spacing: 6) {
                            Image(systemName: "ruler")
                                .font(.system(size: 9))
                            Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height)) px")
                        }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            } else {
                ProgressView("Loading image…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            await load()
        }
    }

    private var checkerboard: some View {
        Color.black.opacity(0.25)
    }

    private func load() async {
        image = nil
        pixelSize = nil
        errorMessage = nil
        let url = url
        let loaded = await Task.detached(priority: .userInitiated) { () -> (NSImage, CGSize)? in
            guard let image = NSImage(contentsOf: url) else { return nil }
            let rep = image.representations.first
            let size = rep.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
            return (image, size)
        }.value
        guard !Task.isCancelled else { return }
        if let loaded {
            image = loaded.0
            pixelSize = loaded.1.width > 0 ? loaded.1 : nil
        } else {
            errorMessage = "This image could not be decoded."
        }
    }
}
