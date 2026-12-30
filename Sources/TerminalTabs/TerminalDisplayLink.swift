import AppKit
import QuartzCore

@MainActor
final class TerminalDisplayLink: NSObject {
    nonisolated static let framesPerSecond: Float = 60

    private let onFrame: () -> Void
    private var displayLink: CADisplayLink?
    private var fallbackTimer: Timer?

    private var screenObserver: (any NSObjectProtocol)?

    init(onFrame: @escaping () -> Void) {
        self.onFrame = onFrame
        super.init()
        start()
        // A CADisplayLink is bound to one screen and can stop firing after
        // display changes. Rebuild it to keep session maintenance and fallback
        // PTY polling running.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        }
    }

    isolated deinit {
        stop()
    }

    func stop() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    /// Tear down and rebuild the active ticker, preserving the screen observer
    /// so repeated display changes keep working.
    private func restart() {
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        start()
    }

    @objc private func displayLinkTick(_ sender: CADisplayLink) {
        onFrame()
    }

    private func start() {
        if let link = NSScreen.main?.displayLink(
            target: self,
            selector: #selector(displayLinkTick(_:))
        ) {
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: Self.framesPerSecond,
                maximum: Self.framesPerSecond,
                preferred: Self.framesPerSecond
            )
            link.add(to: .main, forMode: .common)
            displayLink = link
            return
        }

        let timer = Timer(timeInterval: 1 / TimeInterval(Self.framesPerSecond), repeats: true) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.onFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }
}
