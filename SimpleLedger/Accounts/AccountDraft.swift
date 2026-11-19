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
    /// Meaningful for bank cards only.
    private(set) var primaryCurrency = CurrencyTable.legacyCode
    private(set) var lines: [AccountLineDraft]
    /// The primary currency can be chosen: a new account, or an existing one
    /// that becomes a bank card. Fixed once a bank card exists (3.0).
    private(set) var canChoosePrimary = true

    init() {
        lines = [AccountLineDraft(id: UUID(), currency: CurrencyTable.legacyCode, initialBalanceText: "0.00")]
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
    }

    var availableCurrencies: [Currency] {
        CurrencyTable.all.filter { currency in !lines.contains { $0.currency == currency.code } }
    }

    func isPrimaryLine(_ line: AccountLineDraft) -> Bool {
        type.hasPrimaryCurrency && line.currency == primaryCurrency
    }

    mutating func setType(_ newType: SGDAccountType) {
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
    mutating func setPrimary(_ code: String) {
        guard canChoosePrimary, type.hasPrimaryCurrency else { return }
        if !lines.contains(where: { $0.currency == code }) {
            if let index = lines.firstIndex(where: { $0.currency == primaryCurrency }) {
                lines[index].currency = code
            } else {
                addLine(code)
            }
        }
        primaryCurrency = code
        movePrimaryFirst()
    }

    mutating func addLine(_ code: String) {
        guard !lines.contains(where: { $0.currency == code }) else { return }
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
