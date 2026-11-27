import AppKit
import SwiftUI

struct ResizableTerminalAIPane: View {
    static let minimumPaneHeight: CGFloat = 180
    static let dividerHeight: CGFloat = 12

    @ObservedObject var session: TerminalSession
    @ObservedObject var store: TerminalStore
    @ObservedObject var settings: AISettings
    let openDirectoryInNewTab: (URL) -> Void

    @State private var aiPanelHeight: CGFloat = 280
    @State private var dragStartHeight: CGFloat?
    @State private var isHoveringDivider = false
    @State private var isDraggingDivider = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                TerminalSurface(
                    session: session,
                    store: store,
                    openDirectoryInNewTab: openDirectoryInNewTab
                )
                .frame(minHeight: Self.minimumPaneHeight)

                resizeHandle(containerHeight: geometry.size.height)

                AIConversationPanel(session: session, settings: settings)
                    .frame(
                        height: Self.clampedPanelHeight(
                            aiPanelHeight,
                            containerHeight: geometry.size.height
                        )
                    )
            }
            .onChange(of: geometry.size.height) { _, height in
                aiPanelHeight = Self.clampedPanelHeight(
                    aiPanelHeight,
                    containerHeight: height
                )
            }
        }
    }

    private func resizeHandle(containerHeight: CGFloat) -> some View {
        Rectangle()
            .fill(isActive ? TerminalTheme.cyan.opacity(0.08) : .clear)
            .frame(height: Self.dividerHeight)
            .overlay {
                Capsule()
                    .fill(isActive ? TerminalTheme.cyan.opacity(0.8) : .white.opacity(0.18))
                    .frame(width: 48, height: 3)
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    isHoveringDivider = true
                    NSCursor.resizeUpDown.set()
                case .ended:
                    isHoveringDivider = false
                    if !isDraggingDivider { NSCursor.arrow.set() }
                }
            }
            .onDisappear { NSCursor.arrow.set() }
            .gesture(
                // Measure translation in screen space so the handle's own
                // movement while the panel resizes doesn't corrupt the delta.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        isDraggingDivider = true
                        NSCursor.resizeUpDown.set()
                        let startHeight = dragStartHeight ?? aiPanelHeight
                        dragStartHeight = startHeight
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            aiPanelHeight = Self.clampedPanelHeight(
                                startHeight - value.translation.height,
                                containerHeight: containerHeight
                            )
                        }
                    }
                    .onEnded { _ in
                        dragStartHeight = nil
                        isDraggingDivider = false
                        if !isHoveringDivider { NSCursor.arrow.set() }
                    }
            )
            .accessibilityLabel("Resize Terminal AI panel")
            .help("Drag to resize Terminal AI")
    }

    private var isActive: Bool { isHoveringDivider || isDraggingDivider }

    static func clampedPanelHeight(
        _ requestedHeight: CGFloat,
        containerHeight: CGFloat
    ) -> CGFloat {
        let maximumHeight = max(
            minimumPaneHeight,
            containerHeight - minimumPaneHeight - dividerHeight
        )
        return min(max(requestedHeight, minimumPaneHeight), maximumHeight)
    }
}
