import SwiftData
import SwiftUI

/// One line of the talk that is over or about transcribing: 简记's words on the left, the
/// user's choices and pasted answers as bubbles on the right.
struct ChatTalkView: View {
    let line: ChatTalkLine
    let chat: ChatController
    @Environment(\.modelContext) private var modelContext

    private var container: ModelContainer { modelContext.container }
    private var isOpen: Bool { chat.openLineID == line.id }

    var body: some View {
        switch line.kind {
        case .ask:
            reveal {
                VStack(alignment: .leading, spacing: 14) {
                    title(Text("这 \(line.noteIDs.count) 条怎么转录？"))
                    if isOpen { ways.chatRevealBlock() }
                }
            }
        case .chosen(let way):
            bubble { Text(way.title) }
        case .answer:
            bubble {
                VStack(alignment: .leading, spacing: 8) {
                    if !line.noteIDs.isEmpty {
                        Text("\(line.noteIDs.count) 条原话的结果").chatFont(13).foregroundStyle(ChatStyle.note)
                        ChatLine()
                    }
                    Text("外部 AI 的回答")
                }
                .fixedSize()
            }
        case .pasted(let start):
            bubble { Text(verbatim: start) }
        case .noKey:
            words(Text("还没填 API Key，不能用 API 转录。"), [Text("去设置里填好再来，或者用外部 AI 转录。")]) {
                ChatChip(title: String(localized: "去设置")) { chat.opensSettings = true }
                    .accessibilityIdentifier("chatOpenSettings")
            }
        case .copied:
            words(Text("提示词已经复制好了。"), [Text("发给你常用的 AI，再把它的回答粘贴到下面，发给我。")]) { answerButtons }
        case .unreadable:
            words(Text("这段里找不到账目，什么都没记。"), [Text("让它只输出表格，再把回答整段复制给我。")]) { answerButtons }
        case .stillPrompt:
            words(Text("这还是提示词，什么都没记。"), [Text("先把提示词发给你常用的 AI，再复制它的回答。")]) { answerButtons }
        case .question(let text, let detail):
            words(Text(verbatim: text), detail.map { [Text(verbatim: $0)] } ?? []) { EmptyView() }
        case .reply(let text):
            bubble { Text(verbatim: text) }
        case .charge(let id, let text):
            let question = chat.chargeQuestion(id)
            let reply = question.flatMap { question in chat.selection == nil ? { chat.reply(to: question) } : nil }
            words(Text(verbatim: text))
                .chatReplyAction(reply)
                .contextMenu {
                    if let question {
                        Button("回复", systemImage: "arrowshape.turn.up.left") { chat.reply(to: question) }
                            .accessibilityIdentifier("chatMenu-reply")
                    }
                }
                .chatSwipeToReply(reply)
        case .skipped:
            words(Text("好，这句不记。"), [Text("原话还在，想记的时候再点「转录」。")]) { EmptyView() }
        case .recorded, .fare:
            // Shown as "已记 1 笔" and as a question by the timeline.
            EmptyView()
        case .problems(let title, let details):
            words(Text(verbatim: title), details.map { Text(verbatim: $0) }) { answerButtons }
        }
    }

    // MARK: 简记's words

    private func words(_ title: Text) -> some View {
        words(title, []) { EmptyView() }
    }

    private func words<Buttons: View>(_ title: Text, _ details: [Text],
                                      @ViewBuilder buttons: () -> Buttons) -> some View {
        reveal {
            VStack(alignment: .leading, spacing: 6) {
                self.title(title)
                ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                    detail.chatFont(15).foregroundStyle(ChatStyle.note).chatRevealLines()
                }
                if isOpen { ChatFlow { buttons() }.padding(.top, 8).chatRevealBlock() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func title(_ text: Text) -> some View {
        text.chatFont(17, .medium).foregroundStyle(isOpen ? ChatStyle.text : ChatStyle.note)
            .accessibilityIdentifier("chatWords")
            .chatRevealLines()
    }

    private func reveal<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ChatReveal(line.id.uuidString, chat.reveals, content: content)
    }

    private var ways: some View {
        VStack(spacing: 0) {
            ForEach(ChatTalkLine.Way.allCases, id: \.self) { way in
                if way != .api { ChatLine() }
                Button { chat.choose(way, for: line, in: container) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(way.title).chatFont(17, .medium)
                            Text(way.explanation).chatFont(13).foregroundStyle(ChatStyle.note)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(ChatStyle.note).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chatWay-\(way)")
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(ChatStyle.line, lineWidth: 1) }
    }

    // MARK: Pasting

    /// The system's button needs no "允许粘贴" question; its text is the system's.
    @ViewBuilder
    private var answerButtons: some View {
        if chat.otherAI.clipboard is SystemClipboard {
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { @MainActor in chat.receive(text, in: container) }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .tint(ChatStyle.action)
            .frame(minHeight: 44)
        } else {
            // Tests with a stand-in clipboard.
            ChatChip(title: String(localized: "粘贴"), isOn: true) {
                chat.receive(chat.otherAI.clipboard.string() ?? "", in: container)
            }
            .accessibilityIdentifier("chatPaste")
        }
        ChatChip(title: String(localized: "再复制一次")) { chat.copyAgain(for: line, in: container) }
            .accessibilityIdentifier("chatCopyAgain")
    }

    // MARK: The user's side

    private func bubble<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .chatFont(17)
            .foregroundStyle(ChatStyle.sentText)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlay { ChatStyle.bubbleShape.strokeBorder(ChatStyle.line, lineWidth: 0.5) }
            .frame(maxWidth: 290, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("chatAnswer")
            .chatArrives(line.id.uuidString, chat.reveals)
    }
}

private extension ChatTalkLine.Way {
    var title: LocalizedStringKey {
        switch self {
        case .api: "用 API 转录"
        case .otherAI: "用外部 AI 转录"
        case .later: "先等等"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .api: "简记自己转，按次计费"
        case .otherAI: "复制给你的 AI，再贴回来"
        case .later: "先不转，之后再说"
        }
    }
}
