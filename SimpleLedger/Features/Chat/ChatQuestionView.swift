import SwiftData
import SwiftUI

/// The one question that is open now, with its choices. An amount is typed
/// in the input below.
struct ChatQuestionView: View {
    let question: ChatQuestion
    let chat: ChatController
    /// Its place in the chat (`ChatTimeline.Item.id`).
    let id: String
    @Environment(\.modelContext) private var modelContext
    @State private var picksDate = false

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        ChatReveal(id, chat.reveals) { content }
            .onChange(of: question.key) { picksDate = false }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            words.chatSwipeToReply(reply)
            if !question.options.isEmpty {
                ChatFlow {
                    // It has moved up behind other sentences: a number alone
                    // would be a new one, so the answer is written as a reply.
                    if question.key.topic == .fare, question.amountCurrency != nil, chat.typedQuestion?.key != question.key {
                        ChatChip(title: String(localized: "填金额")) { chat.reply(to: question) }
                            .accessibilityIdentifier("chatFareReply")
                    }
                    ForEach(question.options) { chip($0) }
                }
                .padding(.top, 8)
                .chatRevealBlock()
            }
            if picksDate { datePicker }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 选择多条 is about the user's own sentences only.
    private var reply: (() -> Void)? { chat.selection == nil ? { chat.reply(to: question) } : nil }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: question.text).chatFont(18, .medium)
                .chatRevealLines()
                .accessibilityIdentifier("chatQuestion")
                .chatReplyAction(reply)
                .contextMenu {
                    Button("回复", systemImage: "arrowshape.turn.up.left") { chat.reply(to: question) }
                        .accessibilityIdentifier("chatMenu-reply")
                }
            if let detail = question.detail {
                Text(verbatim: detail).chatFont(15).foregroundStyle(ChatStyle.note).chatRevealLines()
            }
            if let hint = chat.hint, hint.key == question.key {
                Text(verbatim: hint.text).chatFont(15).foregroundStyle(ChatStyle.danger)
                    .accessibilityIdentifier("chatQuestionHint")
            }
        }
    }

    private func chip(_ option: ChatQuestion.Option) -> some View {
        ChatChip(title: option.title, isOn: option.answer == .otherDate && picksDate,
                 isDestructive: option.answer == .remove) {
            switch option.answer {
            case .otherDate: picksDate.toggle()
            case .remove: chat.askToRemove(option, for: question)
            default: chat.choose(option, for: question, in: container)
            }
        }
        .accessibilityIdentifier("chatOption")
    }

    private var datePicker: some View {
        DatePicker("日期", selection: Binding(get: { LedgerClock.today }, set: { date in
            let day = LedgerTransaction.transactionCalendar.startOfDay(for: date)
            chat.choose(.init(answer: .date(day), title: CandidatePresentation.dayText(day)), for: question, in: container)
        }), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }
}
