import Lottie
import SwiftUI
import UIKit

/// 2.8: the「简记」strokes from `jianji_writing.json`, scrubbed every screen
/// refresh to follow the loading progress, tinted with a gradient and a blue glow.
struct WritingAnimationView: UIViewRepresentable {
    /// Real loading progress, 0…1. The strokes never get ahead of it.
    let target: Double

    func makeUIView(context: Context) -> WritingGlowView { WritingGlowView() }

    func updateUIView(_ view: WritingGlowView, context: Context) {
        view.target = target
    }
}

final class WritingGlowView: UIView {
    /// 3.0: frames before the first stroke starts are blank; writing begins
    /// here so the first stroke starts as soon as the background appears.
    static let firstStrokeFrame: AnimationFrameTime = 12
    /// Frame where the last stroke is complete; frames after it are a still hold.
    static let finalFrame: AnimationFrameTime = 180
    static let canvasAspectRatio: CGFloat = 1030.0 / 520.0

    var target: Double = 0

    private var pacer = SplashPacer()
    private let lottie: LottieAnimationView
    private let tightGlow = UIView()
    private let gradientView = GradientView()
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var elapsed: CFTimeInterval = 0

    override init(frame: CGRect) {
        lottie = LottieAnimationView(
            animation: LottieAnimation.named("jianji_writing", bundle: .main),
            configuration: LottieConfiguration(renderingEngine: .mainThread)
        )
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        lottie.contentMode = .scaleAspectFit
        lottie.backgroundBehavior = .pauseAndRestore
        lottie.currentFrame = Self.firstStrokeFrame

        let gradient = gradientView.layer as! CAGradientLayer
        gradient.colors = [
            UIColor.white.cgColor,
            UIColor(red: 0xBF / 255, green: 0xE3 / 255, blue: 1, alpha: 1).cgColor,
            UIColor(red: 0xD9 / 255, green: 0xC8 / 255, blue: 1, alpha: 1).cgColor,
        ]
        gradient.locations = [0, 0.5, 1]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        // The white strokes are only used as the gradient's shape.
        gradientView.mask = lottie

        let glowColor = UIColor(red: 0.30, green: 0.58, blue: 1, alpha: 1).cgColor
        tightGlow.layer.shadowColor = glowColor
        tightGlow.layer.shadowOffset = .zero
        tightGlow.layer.shadowRadius = 4
        tightGlow.layer.shadowOpacity = 0.9
        layer.shadowColor = glowColor
        layer.shadowOffset = .zero
        layer.shadowRadius = 18
        layer.shadowOpacity = 0.55

        tightGlow.addSubview(gradientView)
        addSubview(tightGlow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        tightGlow.frame = bounds
        gradientView.frame = bounds
        lottie.frame = gradientView.bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            displayLink?.invalidate()
            displayLink = nil
        } else if displayLink == nil {
            let link = CADisplayLink(target: DisplayLinkProxy(owner: self), selector: #selector(DisplayLinkProxy.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            lastTimestamp = nil
        }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let dt = lastTimestamp.map { link.timestamp - $0 } ?? 0
        lastTimestamp = link.timestamp
        elapsed += dt

        let before = pacer.shown
        pacer.advance(toward: target, by: dt)
        if pacer.shown != before {
            lottie.currentFrame = Self.firstStrokeFrame + pacer.shown * (Self.finalFrame - Self.firstStrokeFrame)
        }
        // A slow, faint breathing of the outer glow, so a pause never looks frozen.
        // The strokes themselves stay exactly as they are.
        let breath = sin(elapsed * 2 * .pi / 2.5)
        layer.shadowOpacity = Float(0.55 + 0.12 * breath)
    }
}

private final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
}

/// CADisplayLink retains its target; this keeps the view free to deallocate.
private final class DisplayLinkProxy: NSObject {
    weak var owner: WritingGlowView?

    init(owner: WritingGlowView) { self.owner = owner }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.tick(link)
    }
}
