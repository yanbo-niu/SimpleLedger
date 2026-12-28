import SwiftData
import SwiftUI

/// 「一共 4 笔，对吗？」：所有等同意的结果在一张卡片里。不同意时点一笔来改。
struct ChatResultCard: View {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var container: ModelContainer { modelContext.container }
    private var review: PendingReviewController { chat.review }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).chatFont(18, .semibold).padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("chatCardTitle")
            ForEach(review.groups) { group in
                ForEach(group.snapshot.candidates) { candidate in
                    ChatLine()
                    row(candidate, in: group)
                    if chat.fixTarget == .init(sourceID: group.sourceID, candidateID: candidate.id) {
                        ChatFixPanel(chat: chat, candidate: candidate, group: group)
                    }
                }
                groupNotes(group)
            }
            ChatLine()
            buttons.padding(.top, 14)
        }
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 16, trailing: 18))
        .background(ChatStyle.card, in: shape)
        .overlay { shape.strokeBorder(ChatStyle.line, lineWidth: 0.5) }
        .disabled(chat.isTranscribing)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    private var title: LocalizedStringKey {
        if chat.candidateCount == 0 { return "没认出账目" }
        if !chat.isFixing { return "一共 \(chat.candidateCount) 笔，对吗？" }
        return chat.fixTarget == nil ? "哪一笔不对？点它" : "改哪里？"
    }

    // MARK: Rows

    private func row(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> some View {
        let missing = missingText(candidate, in: group)
        let content = ChatRecordLayout {
            VStack(alignment: .leading, spacing: 3) {
                ChatRecordText(title: candidate.transactionDescription.isEmpty ? String(localized: "内容待补充") : candidate.transactionDescription,
                               details: [details(candidate)], changes: changes(candidate), titleSize: 17)
                if let missing {
                    Text(verbatim: missing).chatFont(13).foregroundStyle(ChatStyle.warning)
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("chatMissing")
                }
            }
            amount(candidate)
        }
        .frame(minHeight: 60)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // Tappable while correcting, or when something is still missing.
        return Group {
            if chat.isFixing || missing != nil {
                Button { chat.pick(candidate, in: group) } label: { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityIdentifier("chatCandidate")
    }

    @ViewBuilder
    private func amount(_ candidate: ParsedTransactionCandidate) -> some View {
        if candidate.type == .nonPersonalPayment, candidate.actualAmountCents == 0 {
            // 代付: nothing of it is the user's own; the account change is written below.
            let code = candidate.currency ?? CurrencyTable.legacyCode
            ChatAmount(currency: code, number: Money.unsignedGrouped(0, currency: code), size: 22)
        } else if let shown = CandidatePresentation.rowAmount(candidate) {
            let parts = shown.text.split(separator: " ", maxSplits: 1).map(String.init)
            let sign = parts[0].hasPrefix("+") ? "+" : ""
            ChatAmount(currency: String(parts[0].dropFirst(sign.count)), number: sign + (parts.last ?? ""), size: 22,
                       isIncome: shown.cents > 0)
        } else {
            ChatAmount(currency: candidate.currency ?? CurrencyTable.legacyCode, number: "?", size: 22)
        }
    }

    /// "12月27日，正餐，DBS"
    private func details(_ candidate: ParsedTransactionCandidate) -> String {
        let date = candidate.transactionDate.map { CandidatePresentation.dayText($0) } ?? String(localized: "日期待补充")
        // The accounts of a 兑换／转账 are in the line below.
        let parts = candidate.type == .internalTransfer ? [String(localized: "兑换 / 转账")]
            : CandidatePresentation.subtitleParts(candidate, names: review.accountNames)
        return ([date] + parts).joined(separator: AppText.comma)
    }

    /// Only when they differ from the personal amount (代付、转账、外币).
    private func changes(_ candidate: ParsedTransactionCandidate) -> [String] {
        guard CandidatePresentation.movementsDiffer(candidate) || candidate.hasCrossCurrencyMovement else { return [] }
        return ChatMovementText.lines(ChatMovementText.changes(of: candidate, names: review.accountNames),
                                      type: candidate.type, actual: candidate.actualAmountCents)
    }

    private func missingText(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> String? {
        let titles = review.fixItems(for: group).compactMap { item -> String? in
            switch item {
            case .amount(let id, _), .account(let id), .doubts(let id, _), .other(let id, _):
                id == candidate.id ? item.title : nil
            case .groupDoubts: nil
            }
        }
        return titles.isEmpty ? nil : titles.joined(separator: AppText.period)
    }

    /// What concerns the whole sentence: a doubt, no record in it, or the
    /// reason it was not posted.
    @ViewBuilder
    private func groupNotes(_ group: PendingReviewGroup) -> some View {
        let quote = PendingReviewController.excerpt(group.snapshot.source.originalText)
        if group.candidateCount == 0 {
            ChatLine()
            VStack(alignment: .leading, spacing: 10) {
                Text("“\(quote)”里没有认出账目。").chatFont(15)
                ChatFlow {
                    ChatChip(title: String(localized: "添加一笔")) { chat.add(to: group) }
                        .accessibilityIdentifier("chatAddRecord")
                    ChatChip(title: String(localized: "无需入账")) { chat.closeWithoutPosting(group, in: container) }
                        .accessibilityIdentifier("chatNoPosting")
                }
            }
            .padding(.vertical, 12)
        }
        if !group.snapshot.ambiguities.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: "“\(quote)”\(group.snapshot.ambiguities.map { AppText.display($0) }.joined(separator: " "))")
                    .chatFont(13).foregroundStyle(ChatStyle.warning)
                ChatChip(title: String(localized: "没问题")) { chat.acknowledge(group, in: container) }
                    .accessibilityIdentifier("chatAcknowledge")
            }
            .padding(.bottom, 12)
        }
        if let reason = review.failures[group.sourceID] ?? balanceReason(group) {
            Text("没记进去：\(reason)").chatFont(13).foregroundStyle(ChatStyle.danger)
                .padding(.bottom, 12)
                .accessibilityIdentifier("chatFailureReason")
        }
    }

    /// A block that no row explains already (e.g. the balance would go below 0).
    private func balanceReason(_ group: PendingReviewGroup) -> String? {
        guard group.candidateCount > 0, review.fixItems(for: group).isEmpty else { return nil }
        return group.blockReason
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        if chat.isFixing {
            wideButton("改好了", filled: true) { chat.finishFixing(in: container) }
                .accessibilityIdentifier("chatFixDone")
        } else {
            // Large text: one above the other, 同意 first.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) { agree; disagree }
            } else {
                HStack(spacing: 10) { disagree; agree }
            }
        }
    }

    private var disagree: some View {
        wideButton("不同意", filled: false) { chat.disagree() }
            .disabled(chat.candidateCount == 0)
            .accessibilityIdentifier("chatDisagree")
    }

    private var agree: some View {
        wideButton("同意", filled: true) { chat.agree(in: container) }
            .disabled(chat.agreeable.isEmpty)
            .opacity(chat.agreeable.isEmpty ? 0.4 : 1)
            .accessibilityIdentifier("chatAgree")
    }

    private func wideButton(_ title: LocalizedStringKey, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).chatFont(17, .semibold)
                .foregroundStyle(filled ? Color.white : ChatStyle.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(filled ? ChatStyle.action : .clear, in: Capsule())
                .overlay { if !filled { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ChatLine: View {
    var body: some View { Rectangle().fill(ChatStyle.line).frame(height: 0.5).accessibilityHidden(true) }
}

/// 改一笔：先选改哪一项，再选新的值；金额和内容在下面的输入框里打。
struct ChatFixPanel: View {
    @Bindable var chat: ChatController
    let candidate: ParsedTransactionCandidate
    let group: PendingReviewGroup
    @Environment(\.modelContext) private var modelContext
    @State private var picksDate = false
    @State private var confirmsRemoval = false

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChatFlow {
                field(.amount, "金额")
                field(.category, "分类")
                field(.account, "账户")
                field(.date, "日期")
                field(.description, "内容")
                ChatChip(title: String(localized: "删掉"), isDestructive: true) { confirmsRemoval = true }
                    .accessibilityIdentifier("chatFixRemove")
                    .confirmationDialog("删掉这一笔？", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                        Button("删掉", role: .destructive) { chat.removeRecord(in: container) }
                        Button("取消", role: .cancel) { }
                    }
            }
            if let field = chat.fixField, !chat.isTypingFix {
                ChatLine()
                choices(field)
            }
        }
        .padding(.bottom, 14)
        .onChange(of: chat.fixField) { picksDate = false }
    }

    private func field(_ field: ChatController.FixField, _ title: LocalizedStringResource) -> some View {
        ChatChip(title: String(localized: title), isOn: chat.fixField == field) { chat.choose(field) }
            .accessibilityIdentifier("chatFix-\(field)")
    }

    @ViewBuilder
    private func choices(_ field: ChatController.FixField) -> some View {
        switch field {
        case .category:
            let categories = candidate.type == .personalIncome ? TransactionCategory.incomeCategories
                : TransactionCategory.expenseCategories
            ChatFlow {
                ForEach(categories, id: \.self) { category in
                    ChatChip(title: category.localizedName, isOn: candidate.category == category) {
                        chat.choose(category: category, in: container)
                    }
                }
            }
        case .account:
            let current = candidate.movements.first?.accountID
            ChatFlow {
                ForEach(chat.review.accountChoices(for: candidate), id: \.self) { id in
                    ChatChip(title: chat.review.accountNames[id] ?? String(localized: "账户不可用"), isOn: current == id) {
                        chat.choose(account: id, in: container)
                    }
                }
                ChatChip(title: String(localized: "未指定"), isOn: candidate.movements.isEmpty) {
                    chat.choose(account: nil, in: container)
                }
            }
        case .date:
            let today = LedgerClock.today
            let days = [today, LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1, to: today) ?? today]
            ChatFlow {
                ForEach(days, id: \.self) { day in
                    ChatChip(title: CandidatePresentation.dayText(day), isOn: candidate.transactionDate == day) {
                        chat.choose(date: day, in: container)
                    }
                }
                ChatChip(title: String(localized: "选日期"), isOn: picksDate) { picksDate.toggle() }
            }
            if picksDate {
                DatePicker("日期", selection: Binding(get: { candidate.transactionDate ?? today },
                                                    set: { chat.choose(date: $0, in: container) }),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, LedgerTransaction.transactionCalendar)
                    .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
            }
        case .amount, .description:
            EmptyView()
        }
    }
}
