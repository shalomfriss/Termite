import Foundation
import UniformTypeIdentifiers

enum ImagePreviewFileDetector {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif", "heic", "heif",
        "webp", "ico", "icns", "svg",
    ]

    static func isImageFile(_ url: URL) -> Bool {
        let fileExtension = url.pathExtension.lowercased()
        if imageExtensions.contains(fileExtension) { return true }
        return UTType(filenameExtension: fileExtension)?.conforms(to: .image) == true
    }
}
