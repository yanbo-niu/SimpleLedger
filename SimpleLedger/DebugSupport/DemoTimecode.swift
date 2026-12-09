#if DEBUG
import QuartzCore
import UIKit

/// Demo video (2026-12-09): the simulator recording's frame times drift
/// against the clock the UI test uses for its shot marks, so captions came out
/// seconds off. In demo mode a 3 pt strip across the very top of the screen
/// shows the current time (lower 32 bits of Unix milliseconds) as 32
/// black/white blocks, most significant first. `scripts/make_demo_video.py`
/// reads it to find each shot in the recording, then crops the strip away.
/// Updated from a background queue with explicit Core Animation
/// transactions, so the app's main thread stays idle for the UI test.
enum DemoTimecode {
    static let bits = 32
    static let height: CGFloat = 3

    private static var timer: DispatchSourceTimer?

    @MainActor
    static func install(in view: UIView, width: CGFloat) {
        guard timer == nil else { return }
        let strip = CALayer()
        strip.frame = CGRect(x: 0, y: 0, width: width, height: height)
        var blocks: [CALayer] = []
        for index in 0..<bits {
            let block = CALayer()
            let x = (width * CGFloat(index) / CGFloat(bits)).rounded()
            let next = (width * CGFloat(index + 1) / CGFloat(bits)).rounded()
            block.frame = CGRect(x: x, y: 0, width: next - x, height: height)
            block.backgroundColor = UIColor.black.cgColor
            strip.addSublayer(block)
            blocks.append(block)
        }
        view.layer.addSublayer(strip)
        nonisolated(unsafe) let layers = blocks
        let black = UIColor.black.cgColor, white = UIColor.white.cgColor
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "demo.timecode"))
        source.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(5))
        source.setEventHandler {
            let value = UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince1970 * 1000))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, layer) in layers.enumerated() {
                let on = (value >> UInt32(bits - 1 - index)) & 1 == 1
                layer.backgroundColor = on ? white : black
            }
            CATransaction.commit()
            CATransaction.flush()
        }
        source.resume()
        timer = source
    }
}
#endif
