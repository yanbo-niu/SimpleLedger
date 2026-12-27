import SwiftUI

/// The user's own sentence. Solid until it is transcribed, then the same
/// shape in outline.
struct ChatBubble: View {
    let message: ChatMessage
    let isPending: Bool

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 7,
                               topTrailingRadius: 22, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(verbatim: message.record.originalText)
                .chatFont(17)
                .lineSpacing(4)
                .foregroundStyle(message.isUntranscribed ? ChatStyle.bubbleText : ChatStyle.sentText)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background { if message.isUntranscribed { shape.fill(ChatStyle.bubble) } }
                .overlay { if !message.isUntranscribed { shape.strokeBorder(ChatStyle.line, lineWidth: 0.5) } }
                .accessibilityValue(message.isUntranscribed ? String(localized: "还没转录") : "")
                .accessibilityIdentifier("chatBubble")
            if let failure = message.failure {
                Text(verbatim: failure).chatFont(13).foregroundStyle(ChatStyle.danger)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("chatFailure")
            } else if let note {
                Text(verbatim: note).chatFont(13).foregroundStyle(ChatStyle.note)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: 290, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// States that neither the card nor a 已记 block explains.
    private var note: String? {
        guard !message.isUntranscribed, !isPending, message.postings.isEmpty else { return nil }
        if message.record.hasValidCompletionReceipt, !message.record.completedWithoutPosting {
            return String(localized: "这条记的账已在账本里删除")
        }
        return message.record.displayStatus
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
            ForEach(postings) { posting in
                ChatRecordLayout {
                    ChatRecordText(title: posting.title, details: [posting.subtitle] + posting.movements, titleSize: 16)
                    ChatAmount(currency: posting.currency, number: posting.number, size: 18, isIncome: posting.isIncome)
                }
                .frame(minHeight: 46)
                .padding(.leading, 26)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chatPosting")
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
    let titleSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).chatFont(titleSize, titleSize > 16 ? .medium : .regular)
            ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                Text(verbatim: detail).chatFont(13).foregroundStyle(ChatStyle.note)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
