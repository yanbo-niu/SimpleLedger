import SwiftUI

/// The user's own sentence. Solid until it is transcribed, then the same
/// shape in outline. A long press opens its menu; a swipe to either side replies.
struct ChatBubble: View {
    let message: ChatMessage
    let isPending: Bool
    var quote: ChatQuote?
    let actions: [ChatController.NoteAction]
    /// 选择多条: whether it is ticked; nil when that is off or it cannot be.
    var isTicked: Bool?
    /// 自己填, for a sentence that could not be transcribed.
    var onFill: (() -> Void)?
    let onAction: (ChatController.NoteAction) -> Void

    private var shape: UnevenRoundedRectangle { ChatStyle.bubbleShape }
    /// Only what the menu offers, so nothing while ticking.
    private var reply: (() -> Void)? { actions.contains(.reply) ? { onAction(.reply) } : nil }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            VStack(alignment: .leading, spacing: 7) {
                if let quote {
                    Text(verbatim: quote.text ?? String(localized: "这句话已删除"))
                        .chatFont(13).foregroundStyle(ChatStyle.note).lineLimit(2)
                        .accessibilityLabel("回复：\(quote.text ?? String(localized: "这句话已删除"))")
                        .accessibilityIdentifier("chatQuote")
                    ChatLine()
                }
                Text(verbatim: message.record.originalText)
                    .chatFont(17)
                    .lineSpacing(4)
                    .accessibilityValue(message.isUntranscribed ? String(localized: "还没转录") : "")
                    .accessibilityIdentifier("chatBubble")
                    .chatReplyAction(reply)
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(message.isUntranscribed ? ChatStyle.text : ChatStyle.sentText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background { if message.isUntranscribed { shape.fill(ChatStyle.bubble) } }
            .overlay { if !message.isUntranscribed { shape.strokeBorder(ChatStyle.line, lineWidth: 0.5) } }
            .contentShape(.contextMenuPreview, shape)
            .contentShape(shape)
            .chatMenu(actions.isEmpty ? nil : ForEach(actions, id: \.self) { menuButton($0) })
            .chatSwipeToReply(reply, maxWidth: 290, alignment: .trailing)
            // In the empty space on the left, so the sentence stays where it is.
            .overlay(alignment: .leading) {
                if let isTicked { ChatTick(isOn: isTicked) }
            }
            if let failure = message.failure {
                failureLine(failure)
            } else if let note {
                Text(verbatim: note).chatFont(13).foregroundStyle(ChatStyle.note)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 290, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func failureLine(_ failure: String) -> some View {
        HStack(spacing: 12) {
            Text("没转成：\(failure)").foregroundStyle(ChatStyle.danger)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("chatFailure")
            if onFill != nil, isTicked != nil {
                // Its room is kept, so nothing moves while ticking.
                Text("自己填").fontWeight(.medium).frame(minHeight: 44).hidden()
            } else if let onFill {
                Button("自己填", action: onFill)
                    .fontWeight(.medium)
                    .foregroundStyle(ChatStyle.link)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("chatFill")
            }
        }
        .chatFont(15)
        .buttonStyle(.plain)
    }

    private func menuButton(_ action: ChatController.NoteAction) -> some View {
        Group {
            switch action {
            case .reply: Button("回复", systemImage: "arrowshape.turn.up.left") { onAction(action) }
            case .edit: Button("编辑", systemImage: "pencil") { onAction(action) }
            case .select: Button("选择多条", systemImage: "checkmark.circle") { onAction(action) }
            case .delete: Button("删除", systemImage: "trash", role: .destructive) { onAction(action) }.tint(ChatStyle.danger)
            }
        }
        .accessibilityIdentifier("chatMenu-\(action)")
    }

    /// States that neither the card nor a 已记 block explains.
    private var note: String? {
        guard !message.isUntranscribed, !isPending, !message.isLinked, message.postings.isEmpty else { return nil }
        if message.record.hasValidCompletionReceipt, !message.record.completedWithoutPosting {
            return String(localized: "这条记的账已在账本里删除")
        }
        return message.record.displayStatus
    }
}

/// A round check mark: blue when chosen.
struct ChatTick: View {
    let isOn: Bool

    var body: some View {
        Circle().fill(isOn ? ChatStyle.action : .clear)
            .overlay {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                } else {
                    Circle().strokeBorder(ChatStyle.note, lineWidth: 1)
                }
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}

/// "已记 4 笔" and its records; no card around them.
struct ChatPostedBlock: View {
    let postings: [ChatPosting]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ChatCoin()
                Text("已记 \(postings.count) 笔").chatFont(15, .medium)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("chatPosted")
            .chatRevealBlock()
            ForEach(postings) { posting in
                ChatRecordLayout {
                    ChatRecordText(title: posting.title, details: [posting.subtitle], changes: posting.movements,
                                   titleSize: 16)
                    ChatAmount(currency: posting.currency, number: posting.number, size: 18, isIncome: posting.isIncome)
                }
                .frame(minHeight: 46)
                .padding(.leading, 26)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chatPosting")
                .chatRevealBlock()
            }
        }
    }
}

/// Name and amount side by side; at accessibility sizes the amount gets its
/// own line, so names are not squeezed into a narrow column.
struct ChatRecordLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }
    }
}

/// Name over its grey details, taking the width the amount leaves.
struct ChatRecordText: View {
    let title: String
    let details: [String]
    /// What happens to the accounts, not grey: it is easy to miss.
    var changes: [String] = []
    let titleSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).chatFont(titleSize, titleSize > 16 ? .medium : .regular)
            ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                Text(verbatim: detail).chatFont(13).foregroundStyle(ChatStyle.note)
            }
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                Text(verbatim: change).chatFont(13).foregroundStyle(ChatStyle.text)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    /// No menu at all without anything to choose: a long press does nothing.
    @ViewBuilder
    func chatMenu(_ items: (some View)?) -> some View {
        if let items { contextMenu { items } } else { self }
    }
}
