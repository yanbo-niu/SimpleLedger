import Foundation

struct AccountLineDraft: Identifiable, Equatable {
    /// The row's ID; a new line gets a fresh one.
    let id: UUID
    var currency: String
    var initialBalanceText: String
}

/// Value-only editing of one account and its currency lines; cancelled forms
/// never touch SwiftData objects.
struct AccountDraft: Equatable {
    var name = ""
    private(set) var type: SGDAccountType = .bank
    var aliases: [String] = []
    /// A bank card's primary currency, or the only currency of a transport
    /// card or "other" account; unused for cash.
    private(set) var primaryCurrency = CurrencyTable.legacyCode
    private(set) var lines: [AccountLineDraft]
    /// The primary currency can be chosen: a new account, or an existing one
    /// that becomes a bank card. Fixed once a bank card exists (3.0).
    private(set) var canChoosePrimary = true
    /// A form for an account not saved yet.
    private(set) var isNew = true
    /// Saved opening amounts of existing lines, and their current balances
    /// (opening plus records) once the editor has loaded them.
    private var savedOpenings: [UUID: Int64] = [:]
    private var ledgerBalances: [UUID: Int64]?

    /// 3.0 (2026-11-23): a new account starts in the current location's
    /// default currency, not always SGD.
    init(defaultCurrency: String = LocationSettings().defaultCurrency) {
        let code = CurrencyTable.currency(defaultCurrency) != nil ? defaultCurrency : CurrencyTable.legacyCode
        primaryCurrency = code
        lines = [AccountLineDraft(id: UUID(), currency: code, initialBalanceText: "0.00")]
    }

    init(group: AccountGroupSnapshot) {
        name = group.name
        type = group.type
        aliases = group.aliases
        primaryCurrency = group.primaryCurrency ?? group.lines.first?.currency ?? CurrencyTable.legacyCode
        lines = group.lines.map {
            AccountLineDraft(id: $0.id, currency: $0.currency,
                             initialBalanceText: Money.formatted($0.initialBalanceCents, currency: $0.currency))
        }
        canChoosePrimary = !group.type.hasPrimaryCurrency
        isNew = false
        savedOpenings = Dictionary(uniqueKeysWithValues: group.lines.map { ($0.id, $0.initialBalanceCents) })
    }

    /// Bank cards and single-currency accounts show a primary-currency row.
    var showsPrimary: Bool { type.hasPrimaryCurrency || type.isSingleCurrency }

    /// A single-currency account's currency is chosen only while creating it;
    /// once saved it is fixed like a bank card's (用户确认 2026-11-23).
    var canPickPrimary: Bool { type.isSingleCurrency ? isNew : canChoosePrimary }

    /// Currencies the "添加币种" menu offers; none for single-currency types.
    var availableCurrencies: [Currency] {
        guard !type.isSingleCurrency else { return [] }
        return CurrencyTable.all.filter { currency in !lines.contains { $0.currency == currency.code } }
    }

    func isPrimaryLine(_ line: AccountLineDraft) -> Bool {
        showsPrimary && line.currency == primaryCurrency
    }

    mutating func setLedgerBalances(_ balances: [UUID: Int64]?) {
        ledgerBalances = balances
    }

    /// The line's balance after saving this form: its recorded balance with
    /// the typed opening amount in place of the saved one. Nil when unknown
    /// (balances not loaded, or the typed amount is not valid).
    func balanceAfterSave(_ line: AccountLineDraft) -> Int64? {
        let text = line.initialBalanceText.trimmingCharacters(in: .whitespaces)
        let typed: Int64
        if text.isEmpty { typed = 0 } else {
            guard let cents = try? Money.cents(from: text, allowsSign: true,
                                               decimals: CurrencyTable.decimals(line.currency),
                                               invalid: AccountError.invalidBalance,
                                               outOfRange: AccountError.balanceOutOfRange) else { return nil }
            typed = cents
        }
        guard let saved = savedOpenings[line.id] else { return typed }
        guard let recorded = ledgerBalances?[line.id] else { return nil }
        let (withoutSaved, o1) = recorded.subtractingReportingOverflow(saved)
        let (result, o2) = withoutSaved.addingReportingOverflow(typed)
        return o1 || o2 ? nil : result
    }

    /// Switching to a transport card or "other" keeps one currency: the bank
    /// card's primary, or a cash account's first line. Other lines are removed
    /// only when every one of them ends at zero; otherwise the switch is
    /// refused and nothing changes.
    mutating func setType(_ newType: SGDAccountType) throws {
        if newType.isSingleCurrency, !type.isSingleCurrency {
            let keep = type.hasPrimaryCurrency && lines.contains(where: { $0.currency == primaryCurrency })
                ? primaryCurrency : (lines.first?.currency ?? primaryCurrency)
            if let blocking = lines.first(where: { $0.currency != keep && balanceAfterSave($0) != 0 }) {
                throw AccountError.otherCurrencyHasBalance(type: newType.localizedName, currency: blocking.currency)
            }
            lines.removeAll { $0.currency != keep }
            if lines.isEmpty { addLine(keep) }
            primaryCurrency = keep
        }
        type = newType
        guard newType.hasPrimaryCurrency else { return }
        if !lines.contains(where: { $0.currency == primaryCurrency }) {
            primaryCurrency = lines.first?.currency ?? CurrencyTable.legacyCode
        }
        if lines.isEmpty { addLine(primaryCurrency) }
        movePrimaryFirst()
    }

    /// New bank card: the primary line follows the choice; an existing line of
    /// that currency becomes the primary line instead of being duplicated.
    /// 3.0: only an unsaved line is renamed. A saved line keeps its currency
    /// (saving never changes it), so a new primary gets a line of its own.
    mutating func setPrimary(_ code: String) {
        guard canPickPrimary, showsPrimary else { return }
        if !lines.contains(where: { $0.currency == code }) {
            if let index = lines.firstIndex(where: { $0.currency == primaryCurrency && savedOpenings[$0.id] == nil }) {
                lines[index].currency = code
            } else {
                addLine(code)
            }
        }
        primaryCurrency = code
        movePrimaryFirst()
    }

    mutating func addLine(_ code: String) {
        guard !(type.isSingleCurrency && !lines.isEmpty), !lines.contains(where: { $0.currency == code }) else { return }
        lines.append(AccountLineDraft(id: UUID(), currency: code, initialBalanceText: "0.00"))
    }

    /// The primary line of a bank card cannot be removed.
    mutating func removeLine(_ id: UUID) {
        guard let line = lines.first(where: { $0.id == id }), !isPrimaryLine(line) else { return }
        lines.removeAll { $0.id == id }
    }

    mutating func setBalanceText(_ text: String, for id: UUID) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[index].initialBalanceText = text
    }

    /// Opening amounts per line ID. Existing negative amounts stay valid; the
    /// 3.0 form has no way to enter a new minus sign.
    func validatedBalances() throws -> [UUID: Int64] {
        guard !lines.isEmpty else { throw AccountError.missingCurrency }
        guard Set(lines.map(\.currency)).count == lines.count,
              lines.allSatisfy({ CurrencyTable.currency($0.currency) != nil }) else {
            throw AccountError.duplicateCurrency
        }
        if type.hasPrimaryCurrency, !lines.contains(where: { $0.currency == primaryCurrency }) {
            throw AccountError.missingPrimaryLine
        }
        if type.isSingleCurrency, lines.count != 1 { throw AccountError.singleCurrencyOnly }
        var result: [UUID: Int64] = [:]
        for line in lines {
            result[line.id] = try Money.cents(from: line.initialBalanceText, allowsSign: true,
                                              decimals: CurrencyTable.decimals(line.currency),
                                              invalid: AccountError.invalidBalance,
                                              outOfRange: AccountError.balanceOutOfRange)
        }
        return result
    }

    private mutating func movePrimaryFirst() {
        guard let index = lines.firstIndex(where: { $0.currency == primaryCurrency }), index > 0 else { return }
        lines.insert(lines.remove(at: index), at: 0)
    }
}
