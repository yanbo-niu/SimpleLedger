import QuartzCore

/// Waits for screen refreshes, so launch work starts only after the frames
/// before it were handed to the screen and the splash strokes can move between steps.
@MainActor
enum FrameClock {
    static func nextFrames(_ count: Int = 1) async {
        for _ in 0..<max(count, 1) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                OneShotFrame.wait { continuation.resume() }
            }
        }
    }
}

private final class OneShotFrame: NSObject {
    private var done: (() -> Void)?
    private var link: CADisplayLink?

    static func wait(_ done: @escaping () -> Void) {
        let waiter = OneShotFrame()
        waiter.done = done
        // CADisplayLink retains its target until invalidated, which keeps the waiter alive.
        let link = CADisplayLink(target: waiter, selector: #selector(tick))
        waiter.link = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        link?.invalidate()
        link = nil
        let finish = done
        done = nil
        finish?()
    }
}
