#if DEBUG
import UIKit

/// Demo video (2026-12-09): the simulator recording shows no finger, so in
/// demo mode a soft circle appears where the screen is touched and fades out.
/// Only installed when `DemoRecordingSupport.isEnabled`; it observes touches
/// without taking part in them, and its window ignores touches and VoiceOver.
@MainActor
enum DemoTapIndicator {
    private static var overlay: UIWindow?
    private static var watched = Set<ObjectIdentifier>()
    private static var observer: NSObjectProtocol?

    static func installIfNeeded() {
        guard DemoRecordingSupport.isEnabled, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification,
                                                          object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? UIWindow, window !== overlay else { return }
                attach(to: window)
            }
        }
    }

    private static func attach(to window: UIWindow) {
        guard !watched.contains(ObjectIdentifier(window)), let scene = window.windowScene else { return }
        watched.insert(ObjectIdentifier(window))
        window.addGestureRecognizer(TouchWatcher())
        if overlay == nil {
            let overlayWindow = UIWindow(windowScene: scene)
            overlayWindow.windowLevel = .alert + 10
            overlayWindow.isUserInteractionEnabled = false
            overlayWindow.backgroundColor = .clear
            overlayWindow.accessibilityElementsHidden = true
            let root = UIViewController()
            root.view.backgroundColor = .clear
            root.view.isUserInteractionEnabled = false
            overlayWindow.rootViewController = root
            overlayWindow.isHidden = false
            overlay = overlayWindow
            // Its commits from a background queue can make SwiftUI draw the page
            // on that queue and stop the app. Tests that only need the sample
            // records switch it off.
            if !ProcessInfo.processInfo.arguments.contains("-stage-no-timecode") {
                DemoTimecode.install(in: root.view, width: overlayWindow.bounds.width)
            }
        }
    }

    fileprivate static func show(at point: CGPoint, in window: UIWindow) {
        guard let view = overlay?.rootViewController?.view else { return }
        let location = window.convert(point, to: view)
        let size: CGFloat = 56
        let dot = UIView(frame: CGRect(x: location.x - size / 2, y: location.y - size / 2, width: size, height: size))
        dot.layer.cornerRadius = size / 2
        dot.backgroundColor = UIColor.systemGray.withAlphaComponent(0.45)
        dot.layer.borderColor = UIColor.white.withAlphaComponent(0.8).cgColor
        dot.layer.borderWidth = 2
        dot.isUserInteractionEnabled = false
        view.addSubview(dot)
        // Core Animation directly, not UIView.animate: UI tests wait for
        // UIKit animations to finish after every tap, which would add dead
        // time to the recording.
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.6, 1.0, 1.0, 1.3]
        scale.keyTimes = [0, 0.15, 0.44, 1]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.44, 1]
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.8
        dot.layer.opacity = 0
        dot.layer.add(group, forKey: "tap")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { dot.removeFromSuperview() }
    }

    /// Sees every touch that starts in the window, then steps aside: it never
    /// recognizes, cancels or delays anything.
    private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let window = view as? UIWindow {
                for touch in touches { DemoTapIndicator.show(at: touch.location(in: window), in: window) }
            }
            state = .failed
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif
