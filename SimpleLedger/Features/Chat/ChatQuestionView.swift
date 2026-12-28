import SwiftData
import SwiftUI

/// The one question that is open now, with its choices. An amount is typed
/// in the input below.
struct ChatQuestionView: View {
    let question: ChatQuestion
    let chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @State private var picksDate = false
    @State private var confirmsRemoval = false

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: question.text).chatFont(18, .medium)
                .accessibilityIdentifier("chatQuestion")
                .contextMenu {
                    Button("回复", systemImage: "arrowshape.turn.up.left") { chat.reply(to: question) }
                        .accessibilityIdentifier("chatMenu-reply")
                }
            if let detail = question.detail {
                Text(verbatim: detail).chatFont(15).foregroundStyle(ChatStyle.note)
            }
            if let hint = chat.hint, hint.key == question.key {
                Text(verbatim: hint.text).chatFont(15).foregroundStyle(ChatStyle.danger)
                    .accessibilityIdentifier("chatQuestionHint")
            }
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
            }
            if picksDate { datePicker }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: question.key) { picksDate = false }
    }

    private func chip(_ option: ChatQuestion.Option) -> some View {
        ChatChip(title: option.title, isOn: option.answer == .otherDate && picksDate,
                 isDestructive: option.answer == .remove) {
            switch option.answer {
            case .otherDate: picksDate.toggle()
            case .remove: confirmsRemoval = true
            default: chat.choose(option, for: question, in: container)
            }
        }
        .accessibilityIdentifier("chatOption")
        .confirmationDialog("删掉这一笔？", isPresented: Binding(
            get: { confirmsRemoval && option.answer == .remove }, set: { confirmsRemoval = $0 }
        ), titleVisibility: .visible) {
            Button("删掉", role: .destructive) { chat.choose(option, for: question, in: container) }
            Button("取消", role: .cancel) { }
        }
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
