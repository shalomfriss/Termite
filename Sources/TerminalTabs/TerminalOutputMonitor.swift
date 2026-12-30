import Foundation

@MainActor
final class TerminalOutputMonitor {
    private let source: any DispatchSourceRead
    private let onOutput: () -> Void
    private var rearmTimer: Timer?

    init(descriptor: Int32, onOutput: @escaping () -> Void) {
        self.onOutput = onOutput
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readable() }
        }
        source.activate()
    }

    isolated deinit {
        source.cancel()
        if let rearmTimer {
            rearmTimer.invalidate()
            source.resume()
        }
    }

    private func readable() {
        // Read the first available output immediately. Give AppKit time to draw
        // between batches when a process continuously fills the PTY.
        source.suspend()
        let timer = Timer(
            timeInterval: 1 / TimeInterval(TerminalDisplayLink.framesPerSecond),
            repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rearmTimer = nil
                self.source.resume()
            }
        }
        rearmTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        onOutput()
    }
}
