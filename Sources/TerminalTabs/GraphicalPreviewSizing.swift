import CoreGraphics

enum GraphicalPreviewSizing {
    static let minimumWidth: CGFloat = 240
    static let defaultWidth: CGFloat = 360
    // Keep only a thin strip of the file list uncovered while docked so the
    // user can still pick another file; full-screen mode covers everything.
    static let minimumUncoveredWidth: CGFloat = 120
    static let resizeHandleWidth: CGFloat = 18
    static let resizeStep: CGFloat = 40

    static func clampedWidth(_ requestedWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        let uncoveredWidth = min(
            minimumUncoveredWidth,
            max(0, containerWidth - minimumWidth - resizeHandleWidth)
        )
        // The preview can grow to fill the rest of the window — there is no
        // fixed cap, so dragging the handle widens it as far as the user wants.
        let maximumAllowedWidth = max(0, containerWidth - uncoveredWidth - resizeHandleWidth)
        let minimumAllowedWidth = min(minimumWidth, maximumAllowedWidth)
        return min(max(requestedWidth, minimumAllowedWidth), maximumAllowedWidth)
    }
}
