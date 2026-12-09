import SwiftUI

struct GraphicalPreviewContainer: View {
    @Binding var width: CGFloat

    let containerWidth: CGFloat
    let item: GraphicalFileItem
    let toggleFullScreen: () -> Void
    let minimize: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            GraphicalPreviewResizeHandle(
                width: $width,
                containerWidth: containerWidth
            )

            GraphicalFilePreviewPane(
                item: item,
                isFullScreen: false,
                toggleFullScreen: toggleFullScreen,
                minimize: minimize
            )
            .frame(width: effectiveWidth)
        }
    }

    private var effectiveWidth: CGFloat {
        GraphicalPreviewSizing.clampedWidth(
            width,
            containerWidth: containerWidth
        )
    }
}
