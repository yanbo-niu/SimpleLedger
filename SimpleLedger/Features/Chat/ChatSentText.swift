import SwiftData
import SwiftUI
import UIKit

/// Keeps the chat input on screen the same as `RawEntryRecorder.input` when a
/// sentence is sent. A keyboard may write its last characters in the same turn
/// as the tap on 发送. The text is then cleared before SwiftUI has drawn those
/// characters; it sees no change and leaves the sentence in the field.
@MainActor
final class ChatSentText {
    /// Lies behind the field, so the field can be found from it.
    fileprivate let marker = UIView()

    /// The nearest text field around the marker.
    private var field: UITextView? {
        var parent = marker.superview
        while let view = parent {
            if let field = Self.textView(in: view) { return field }
            parent = view.superview
        }
        return nil
    }

    private static func textView(in view: UIView) -> UITextView? {
        (view as? UITextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    /// 发送. A refused sentence stays in the field; a sent one leaves it at once.
    func send(_ chat: ChatController, in container: ModelContainer) {
        // Left unconfirmed, the keyboard would write these characters again
        // after the field was cleared.
        if let field, field.markedTextRange != nil { field.unmarkText() }
        if chat.isTypingFix { return chat.sendFix(in: container) }
        if case .edit = chat.composing { return chat.send(in: container) }
        chat.send(in: container)
        if chat.recorder.input.isEmpty { clear() }
    }

    /// In the same turn as the send, so nothing typed later is in it. The
    /// field stays the first responder: the keyboard does not move.
    private func clear() {
        guard let field, field.hasText,
              let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) else { return }
        field.replace(all, withText: "")
    }
}

/// Lies behind the field and takes no touches.
struct ChatSentTextMarker: UIViewRepresentable {
    let sentText: ChatSentText

    func makeUIView(context: Context) -> UIView {
        sentText.marker.isUserInteractionEnabled = false
        sentText.marker.isAccessibilityElement = false
        return sentText.marker
    }

    func updateUIView(_ view: UIView, context: Context) { }
}
