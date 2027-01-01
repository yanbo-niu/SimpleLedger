import SwiftUI
import UIKit

/// How far a message follows the finger, and when letting go starts a reply.
nonisolated enum ChatSwipe {
    /// This far to either side, letting go starts the reply.
    static let threshold: CGFloat = 56
    /// Past the threshold the message only follows a fifth of the way.
    private static let give: CGFloat = 0.2
    private static let furthest: CGFloat = 84

    static func offset(for translation: CGFloat) -> CGFloat {
        let distance = abs(translation)
        let shown = distance <= threshold ? distance : min(furthest, threshold + (distance - threshold) * give)
        return translation < 0 ? -shown : shown
    }

    static func isPast(_ translation: CGFloat) -> Bool { abs(translation) >= threshold }

    /// Only a clearly sideways movement: everything else scrolls the chat.
    static func isSideways(_ velocity: CGPoint) -> Bool { abs(velocity.x) > abs(velocity.y) * 1.5 }
}

extension View {
    /// Swiping the message to either side starts the same reply as 「回复」 in
    /// its long-press menu. nil: it cannot be replied to, so it does not move.
    /// The swipe may start anywhere beside the message too: a short one at the
    /// edge of the screen has no room of its own. The long press stays on the message.
    func chatSwipeToReply(_ reply: (() -> Void)?, maxWidth: CGFloat? = nil,
                          alignment: Alignment = .leading) -> some View {
        modifier(ChatSwipeToReply(reply: reply, maxWidth: maxWidth, alignment: alignment))
    }

    /// 「回复」 among VoiceOver's actions, which has no swipe of its own.
    func chatReplyAction(_ reply: (() -> Void)?) -> some View {
        accessibilityActions { if let reply { Button("回复", action: reply) } }
    }
}

private struct ChatSwipeToReply: ViewModifier {
    let reply: (() -> Void)?
    let maxWidth: CGFloat?
    let alignment: Alignment
    @State private var translation: CGFloat = 0
    /// Once per swipe, also when the finger goes back and forth.
    @State private var hasPassed = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        let offset = ChatSwipe.offset(for: translation)
        content
            .overlay(alignment: offset > 0 ? .leading : .trailing) {
                if offset != 0 { icon.offset(x: offset > 0 ? -38 : 38) }
            }
            // Drawn elsewhere only; the other messages keep their places.
            .offset(x: offset)
            .gesture(swipe)
            .frame(maxWidth: maxWidth, alignment: alignment)
            .frame(maxWidth: .infinity, alignment: alignment)
            // The space beside it apart, so VoiceOver still outlines only the message.
            .background { Color.clear.contentShape(Rectangle()).gesture(swipe).accessibilityHidden(true) }
            .sensoryFeedback(.impact(weight: .light), trigger: hasPassed) { _, passed in passed }
    }

    private var swipe: ChatSwipeGesture {
        ChatSwipeGesture(isEnabled: reply != nil, changed: changed, ended: ended)
    }

    private var icon: some View {
        let isPast = ChatSwipe.isPast(translation)
        return Image(systemName: "arrowshape.turn.up.left.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isPast ? Color.white : ChatStyle.note)
            .frame(width: 28, height: 28)
            .background(isPast ? ChatStyle.action : ChatStyle.sendOff, in: Circle())
            .opacity(min(1, abs(translation) / ChatSwipe.threshold))
            .accessibilityHidden(true)
    }

    private func changed(_ new: CGFloat) {
        translation = new
        if ChatSwipe.isPast(new) { hasPassed = true }
    }

    private func ended(_ final: CGFloat?) {
        hasPassed = false
        withAnimation(reducesMotion ? ChatMotion.swipeBackPlain : ChatMotion.swipeBack) { translation = 0 }
        if let final, ChatSwipe.isPast(final) { reply?() }
    }
}

/// A sideways pan that leaves up and down to the chat. SwiftUI's own drag
/// gesture would hold up the scrolling.
private struct ChatSwipeGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let changed: (CGFloat) -> Void
    /// nil: interrupted, nothing is replied to.
    let ended: (CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            return ChatSwipe.isSideways(pan.velocity(in: pan.view))
        }

        /// The chat scrolls as soon as this one has seen it is not sideways.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let moved = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(moved)
        case .ended: ended(moved)
        case .cancelled, .failed: ended(nil)
        default: break
        }
    }
}
