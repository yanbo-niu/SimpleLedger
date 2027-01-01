import Foundation

/// One thing 简记 asks about a result waiting for 同意 (Beta 版).
struct ChatQuestion: Identifiable, Equatable {
    enum Topic: String {
        case groupDoubt, inconsistent, nature, currency, amount, date, category, account, doubt, other
        /// 阶段 4, not about a waiting result: a day's transport fare
        /// (`detail` is the day), and what a foreign payment really cost
        /// (`sourceID` is the record).
        case fare, charge
    }

    struct Key: Hashable {
        let sourceID: UUID
        /// nil: about the whole note.
        let candidateID: UUID?
        let topic: Topic
        var doubt: String?
        /// The day of a transport fare.
        var detail: String?
    }

    enum Answer: Hashable {
        case account(UUID), unspecified
        case expense, income
        case currency(String)
        case category(TransactionCategory)
        case date(Date), otherDate
        /// 没问题: the doubt was checked.
        case fine
        case remove, edit
        /// 没坐车; 自己填 (opens the fare page).
        case noRide, fillIn
        /// 还不知道: the charge stays in 待补充.
        case notYet
    }

    struct Option: Identifiable, Equatable {
        let answer: Answer
        let title: String
        var id: Answer { answer }
    }

    let key: Key
    let text: String
    var detail: String?
    var options: [Option] = []
    /// The answer is an amount in this currency, typed in the bottom input.
    var amountCurrency: String?
    /// Stored doubts any answer settles.
    var settles: Set<String> = []

    var id: Key { key }
}

/// Which questions are left, made from the missing fields and doubts of the
/// waiting results. No AI is asked and nothing is written here.
@MainActor
enum ChatQuestions {
    /// In the order they are asked: note by note, record by record.
    static func all(for review: PendingReviewController, unspecified: Set<UUID>,
                    today: Date = LedgerClock.today) -> [ChatQuestion] {
        review.groups.flatMap { group -> [ChatQuestion] in
            // A note without any record is dealt with in the card.
            guard group.candidateCount > 0 else { return [] }
            return groupDoubt(group) + group.snapshot.candidates.flatMap {
                questions(about: $0, in: group, review: review, isUnspecified: unspecified.contains($0.id), today: today)
            }
        }
    }

    private static func option(_ answer: ChatQuestion.Answer, _ title: LocalizedStringResource) -> ChatQuestion.Option {
        .init(answer: answer, title: String(localized: title))
    }
    private static var edit: ChatQuestion.Option { option(.edit, "自己改") }
    private static var fine: ChatQuestion.Option { option(.fine, "没问题") }
    private static var remove: ChatQuestion.Option { option(.remove, "删掉这一笔") }

    private static func groupDoubt(_ group: PendingReviewGroup) -> [ChatQuestion] {
        guard !group.snapshot.ambiguities.isEmpty else { return [] }
        let quote = PendingReviewController.excerpt(group.snapshot.source.originalText)
        return [ChatQuestion(key: .init(sourceID: group.sourceID, candidateID: nil, topic: .groupDoubt),
                             text: String(localized: "“\(quote)”有一点要确认"),
                             detail: group.snapshot.ambiguities.map { AppText.display($0) }.joined(separator: " "),
                             options: [fine, edit])]
    }

    private static func questions(about candidate: ParsedTransactionCandidate, in group: PendingReviewGroup,
                                  review: PendingReviewController, isUnspecified: Bool, today: Date) -> [ChatQuestion] {
        let issues = group.issues[candidate.id] ?? []
        let subject = subject(candidate, in: group)
        let isIncome = candidate.type == .personalIncome
        let isPersonal = isIncome || candidate.type == .personalExpense
        func key(_ topic: ChatQuestion.Topic, doubt: String? = nil) -> ChatQuestion.Key {
            .init(sourceID: group.sourceID, candidateID: candidate.id, topic: topic, doubt: doubt)
        }
        // Its fields contradict each other: only the editor can put that right.
        if issues == [PendingReviewController.inconsistentText] {
            return [ChatQuestion(key: key(.inconsistent), text: String(localized: "\(subject)，前后不一致，请改一下"),
                                 options: [edit, remove])]
        }

        var questions: [ChatQuestion] = []
        // What is missing (`PendingFixItem`), and the doubts about it.
        let items = review.fixItems(for: group)
        var doubts = issues.filter { !CandidateIssueText.isFieldCheck($0) }
        func take(_ texts: Set<String>) -> [String] {
            defer { doubts.removeAll(where: texts.contains) }
            return doubts.filter(texts.contains)
        }
        func isMissing(_ texts: String...) -> Bool { issues.contains(where: texts.contains) }
        func shown(_ doubts: [String]) -> String? {
            doubts.isEmpty ? nil : doubts.map { AppText.display($0) }.joined(separator: " ")
        }

        if candidate.type == nil || issues.contains(CandidateIssueText.directionGuessed) {
            questions.append(ChatQuestion(key: key(.nature), text: String(localized: "\(subject)是支出还是收入？"),
                                          options: [option(.expense, "支出"), option(.income, "收入"), edit],
                                          settles: Set(take([CandidateIssueText.directionGuessed]))))
        }
        // 3.16: asked for a 资金往来 too; an outside currency prices only purchases.
        if isPersonal || candidate.type == .nonPersonalPayment, candidate.currency != nil {
            let found = take(CandidateIssueText.currencyDoubts)
            if !found.isEmpty {
                // Choosing it settles this one as well, when the account holds it.
                if !isPersonal { _ = take(CandidateIssueText.accountCurrencyDoubts) }
                questions.append(ChatQuestion(key: key(.currency), text: String(localized: "\(subject)是哪种钱？"),
                                              options: (CurrencyTable.all.map(\.code) + (isPersonal ? outsideCodes(in: group) : []))
                                                  .map { .init(answer: .currency($0), title: CurrencyTable.localizedName($0)) },
                                              settles: Set(found)))
            }
        }
        if items.contains(where: { if case .amount(candidate.id, _) = $0 { true } else { false } }) {
            let code = candidate.currency ?? CurrencyTable.legacyCode
            let text = candidate.paymentMethod == .rmb ? String(localized: "\(subject)折合多少 \(code)？")
                : isIncome ? String(localized: "\(subject)收到多少？") : String(localized: "\(subject)花了多少？")
            questions.append(ChatQuestion(key: key(.amount), text: text, options: [edit], amountCurrency: code))
        }
        let dateDoubt = take([CandidateIssueText.otherAIDateUnreadable])
        if candidate.transactionDate == nil || !dateDoubt.isEmpty {
            let days = [today, LedgerTransaction.transactionCalendar.date(byAdding: .day, value: -1, to: today) ?? today]
            questions.append(ChatQuestion(key: key(.date), text: String(localized: "\(name(candidate, in: group))是哪一天的？"),
                                          detail: shown(dateDoubt),
                                          options: days.map { .init(answer: .date($0), title: CandidatePresentation.dayText($0)) }
                                              + [option(.otherDate, "选日期")],
                                          settles: Set(dateDoubt)))
        }
        if isPersonal {
            let found = take([CandidateIssueText.otherAICategoryNotFound])
            if !found.isEmpty || isMissing(AppText.stored("请确认个人收支分类。")) {
                let categories = isIncome ? TransactionCategory.incomeCategories : TransactionCategory.expenseCategories
                questions.append(ChatQuestion(key: key(.category), text: String(localized: "\(subject)算哪一类？"),
                                              detail: shown(found),
                                              options: categories.map { .init(answer: .category($0), title: $0.localizedName) },
                                              settles: Set(found)))
            }
        }
        let accounts = review.accountChoices(for: candidate)
        // 3.15: it must be charged somewhere, so 未指定 is no answer.
        let isOutside = OutsideCurrencyTable.contains(candidate.currency)
        if isPersonal, candidate.paymentMethod != .rmb, candidate.movements.count <= 1, !accounts.isEmpty {
            let found = take(CandidateIssueText.accountCurrencyDoubts.union([CandidateIssueText.otherAIAccountNotFound]))
            let isMissing = items.contains { if case .account(candidate.id) = $0 { true } else { false } }
            // Beta 版 asks although 未指定 could be posted as it is.
            let isOpen = candidate.paymentMethod == nil && candidate.movements.isEmpty && !isUnspecified
            if isMissing || isOpen || !found.isEmpty {
                questions.append(ChatQuestion(
                    key: key(.account),
                    text: isIncome ? String(localized: "\(subject)，收到哪个账户？")
                        : isOutside ? String(localized: "\(subject)，实际扣的是哪个账户的钱？") : String(localized: "\(subject)，用什么付的？"),
                    detail: shown(found),
                    options: accounts.map {
                        .init(answer: .account($0), title: review.accountNames[$0] ?? String(localized: "账户不可用"))
                    } + (isOutside ? [] : [option(.unspecified, "未指定")]),
                    settles: Set(found)))
            }
        }
        questions += doubts.map { doubt in
            let cannotBePosted = [CandidateIssueText.recordTransferManually, CandidateIssueText.recordAdjustmentManually]
                .contains(doubt)
            return ChatQuestion(key: key(.doubt, doubt: doubt), text: String(localized: "\(subject)，有一点要确认"),
                                detail: AppText.display(doubt), options: [cannotBePosted ? remove : fine, edit],
                                settles: [doubt])
        }
        // Everything else (a transfer's accounts, the name) needs the editor.
        // What has its own question above is not repeated.
        let asked = [String(localized: "日期"), String(localized: "分类"), String(localized: "收支性质")]
        for case .other(candidate.id, let fields) in items {
            let left = fields.filter { !asked.contains($0) }
            guard !left.isEmpty, candidate.type != nil else { continue }
            let list = left.joined(separator: AppText.listComma)
            questions.append(ChatQuestion(key: key(.other), text: String(localized: "\(subject)，还差：\(list)"),
                                          options: [edit, remove]))
        }
        return questions
    }

    /// 3.16: the note names no currency for this record, and the account chosen
    /// now does not hold the one it was given by the place.
    static func isCurrencyMissing(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup,
                                  account: AccountGroupSnapshot?) -> Bool {
        let source = group.snapshot.source
        guard let account, candidate.isPersonal, let currency = candidate.currency,
              currency == CandidateCurrencyDecision.fallbackCurrency(account: nil, location: source.locationCode),
              !account.lines.contains(where: { $0.currency == currency }) else { return false }
        return !CandidateCurrencyDecision.isWritten(currency, in: source.originalText, records: group.snapshot.candidates.count)
    }

    /// 3.15: outside currencies the note names.
    private static func outsideCodes(in group: PendingReviewGroup) -> [String] {
        CurrencyMentions.scan(group.snapshot.source.originalText).reduce(into: []) { codes, match in
            if case let .currency(code) = match, OutsideCurrencyTable.contains(code), !codes.contains(code) { codes.append(code) }
        }
    }

    /// "12月26日的火锅"; without a date only its name.
    private static func subject(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> String {
        let name = name(candidate, in: group)
        guard let date = candidate.transactionDate else { return name }
        return String(localized: "\(CandidatePresentation.dayText(date))的\(name)")
    }

    /// Two records with the same name in one note are told apart by amount.
    private static func name(_ candidate: ParsedTransactionCandidate, in group: PendingReviewGroup) -> String {
        let own = candidate.transactionDescription
        if own.isEmpty { return "“\(PendingReviewController.excerpt(candidate.sourceExcerpt))”" }
        let isRepeated = group.snapshot.candidates.contains { $0.id != candidate.id && $0.transactionDescription == own }
        guard isRepeated, let amount = CandidatePresentation.rowAmount(candidate)?.text else { return own }
        return String(localized: "\(own)（\(amount)）")
    }

    // MARK: Typed answers

    enum Typed: Equatable {
        case amount(Int64)
        case option(ChatQuestion.Option)
        /// Only a number, but not a usable amount.
        case unclear
        /// Something else: an ordinary new note.
        case newNote
    }

    /// Only a bare amount, or exactly one of the choices, counts as an answer.
    static func read(_ text: String, for question: ChatQuestion) -> Typed {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let currency = question.amountCurrency {
            let plain = ["块钱", "块", "元"].first(where: typed.hasSuffix).map { String(typed.dropLast($0.count)) } ?? typed
            if let cents = try? TransportFareAmount.cents(from: plain, currency: currency), cents > 0 { return .amount(cents) }
            let half = plain.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? plain
            let isNumber = half.contains(where: \.isNumber) && half.allSatisfy { $0.isNumber || "+-−.,。｡ ".contains($0) }
            return isNumber ? .unclear : .newNote
        }
        let same = question.options.filter { $0.title.compare(typed, options: .caseInsensitive) == .orderedSame }
        if same.count == 1 { return .option(same[0]) }
        // 美元, USD: any currency by its full name, also one not offered.
        if question.key.topic == .currency, case let .currency(code)? = CurrencyMentions.classify(typed),
           CurrencyMentions.isName(typed, of: code) {
            return .option(.init(answer: .currency(code), title: CurrencyTable.localizedName(code)))
        }
        // "DBS" for the account "DBS 储蓄卡", when only one fits.
        let accounts = question.options.filter {
            guard case .account = $0.answer, typed.count > 1 else { return false }
            return $0.title.range(of: typed, options: .caseInsensitive) != nil
        }
        return accounts.count == 1 ? .option(accounts[0]) : .newNote
    }
}

extension CandidateEditDraft {
    /// 支出 or 收入: the amounts keep their size and take the right sign.
    mutating func setNature(isIncome: Bool) {
        let isPersonal = type == .personalExpense || type == .personalIncome
        type = isIncome ? .personalIncome : .personalExpense
        func signed(_ text: String) -> String {
            let size = text.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
            return size.isEmpty || isIncome ? size : "-" + size
        }
        // An amount of 0 belongs to a 资金往来, not to an expense or income.
        actualAmountText = !isPersonal && actualAmountText == "0.00" ? "" : signed(actualAmountText)
        for index in movementDrafts.indices { movementDrafts[index].amountText = signed(movementDrafts[index].amountText) }
        let allowed = isIncome ? TransactionCategory.incomeCategories : TransactionCategory.expenseCategories
        if let category, !allowed.contains(category) { self.category = nil }
    }

    /// Another currency; the account's own change follows it as in the editor.
    mutating func changeCurrency(_ code: String, groups: [AccountGroupSnapshot]) {
        // 3.16: an account that holds the chosen currency has no problem left.
        if let id = movementDrafts.first?.accountID,
           groups.first(where: { $0.id == id })?.lines.contains(where: { $0.currency == code }) == true {
            settledDoubts.formUnion(CandidateIssueText.accountCurrencyDoubts)
        }
        guard code != currency else { return }
        setCurrency(code)
        syncAccountCurrency(groups: groups)
        if movementDrafts.count == 1, type != .nonPersonalPayment, !hasCrossCurrencyMovement { movementDrafts[0].amountText = actualAmountText }
    }
}
