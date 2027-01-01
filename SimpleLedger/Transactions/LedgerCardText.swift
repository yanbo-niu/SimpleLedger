import Foundation

/// What one record says on a card of the ledger (3.15, the chat interface):
/// the name and "正餐，食堂，DBS" on the left; the amount and, under it, what
/// the accounts changed by when that differs from the amount.
struct LedgerCardText: Equatable {
    struct Note: Equatable {
        let text: String
        /// Something is still to be filled in.
        var isMissing = false
    }

    enum Tone { case spending, income, none }

    let title: String
    let details: String
    let currency: String
    let number: String
    let tone: Tone
    let notes: [Note]

    init(_ record: LedgerTransaction, names: [UUID: String], currencies: [UUID: String]) {
        let posting = ChatTimelineReader.posting(record, names: names, currencies: currencies, showsDay: false)
        let values = try? record.readFinancials()
        title = posting.title
        currency = posting.currency
        number = posting.number
        let actual = record.actualAmountCents
        tone = actual == 0 ? .none : (posting.isIncome ? .income : .spending)

        func name(_ id: UUID) -> String { names[id] ?? String(localized: "账户不可用") }
        var details = ChatTimelineReader.details(of: record, values: values, names: names)
        // The account belongs in the line also where its change is written out.
        if record.type != .internalTransfer, let account = values?.movements.first.map({ name($0.accountID) }),
           !details.contains(where: { $0.contains(account) }) {
            details.append(account)
        }
        self.details = details.joined(separator: AppText.comma)
        var notes: [Note] = []
        if let status = LedgerPresentation.financialStatusText(for: record) { notes.append(.init(text: status)) }
        if let values, actual == 0 || record.isAwaitingAmount
            || values.movements.contains(where: { $0.deltaCents != values.actualAmountCents }) {
            notes += values.movements.map {
                .init(text: ChatMovementText.text(.init(account: name($0.accountID), cents: $0.deltaCents,
                                                        currency: currencies[$0.accountID] ?? CurrencyTable.legacyCode)))
            }
        }
        if record.isAwaitingCharge {
            notes.append(.init(text: String(localized: "实际扣款未补充"), isMissing: true))
        } else if record.isAwaitingAmount, let cross = values?.crossCurrencyAccountID {
            notes.append(.init(text: String(localized: "\(name(cross)) 的金额未补充"), isMissing: true))
        }
        self.notes = notes
    }
}
