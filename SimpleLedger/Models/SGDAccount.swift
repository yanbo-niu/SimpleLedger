import Foundation
import SwiftData

/// Stable storage identifiers for real account balances, not payment methods.
/// Neither RMB payment nor an unspecified account is a tracked account type.
enum SGDAccountType: String, Codable, CaseIterable {
    case bank
    case cash
    case transportCard
    case other

    /// Chinese name for CSV and the AI prompt; never depends on the language.
    var displayName: String { AppText.stored(nameResource) }

    /// On-screen name in the current language.
    var localizedName: String { String(localized: nameResource) }

    private var nameResource: LocalizedStringResource {
        switch self {
        case .bank: "银行卡"
        case .cash: "现金"
        case .transportCard: "交通卡"
        case .other: "其他"
        }
    }

    /// 3.0: only bank cards have a fixed primary currency (用户确认).
    var hasPrimaryCurrency: Bool { self == .bank }

    /// 3.0 (2026-11-23, 用户确认): a transport card or an "other" account holds
    /// exactly one currency, shown as its primary currency in the editor. It
    /// is not stored as a primary currency and never waits for an actual
    /// charge (待补充); money in any other currency is refused.
    var isSingleCurrency: Bool { self == .transportCard || self == .other }
}

/// One currency line of a user account. The entity keeps its pre-3.0 name
/// because it is the table name in the user's store.
///
/// 3.0: an account holding SGD and JPY is two rows sharing `groupID`; every
/// row carries the account's name, type, aliases and primary currency, and
/// the saver changes them together. A pre-3.0 row is its own group, holding
/// SGD. Movements reference a row ID, never a mutable name or alias.
@Model
final class SGDAccount {
    @Attribute(.unique) private(set) var id: UUID
    var name: String
    var type: SGDAccountType
    /// No aliases is represented by an empty collection. Names and aliases are
    /// not unique: the AI suggests an account; the user confirms it on approval.
    var aliases: [String]

    /// Exact signed amount in this row's currency's minor units, including
    /// zero or an opening overdraft. This is only the opening amount, not a
    /// cached balance or personal income. FinancialEngine adds validated formal
    /// transaction movements using checked integer arithmetic.
    var initialBalanceCents: Int64

    // 3.0 additive optional columns; nil keeps the pre-3.0 meaning.
    /// nil: SGD.
    private(set) var currencyCodeRaw: String?
    /// nil: the row is its own group (its own ID).
    private(set) var accountGroupID: UUID?
    /// Bank cards only; nil on a pre-3.0 bank card: SGD.
    private(set) var primaryCurrencyCodeRaw: String?
    /// Set when the user deletes this currency line or the whole account. The
    /// row stays so historical transactions still calculate and show its name;
    /// it leaves every balance total, picker and account card.
    var deletedAt: Date?

    var currencyCode: String { currencyCodeRaw ?? CurrencyTable.legacyCode }
    var groupID: UUID { accountGroupID ?? id }
    var primaryCurrencyCode: String? {
        type.hasPrimaryCurrency ? (primaryCurrencyCodeRaw ?? CurrencyTable.legacyCode) : nil
    }
    var isDeleted: Bool { deletedAt != nil }

    init(
        id: UUID = UUID(),
        name: String,
        type: SGDAccountType,
        aliases: [String] = [],
        initialBalanceCents: Int64 = 0,
        currencyCode: String? = nil,
        groupID: UUID? = nil,
        primaryCurrencyCode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.aliases = aliases
        self.initialBalanceCents = initialBalanceCents
        self.currencyCodeRaw = currencyCode
        self.accountGroupID = groupID
        self.primaryCurrencyCodeRaw = primaryCurrencyCode
        self.deletedAt = nil
    }

    /// Account-level fields shared by every row of a group.
    func setGroupDetails(name: String, type: SGDAccountType, aliases: [String], primaryCurrencyCode: String?) {
        self.name = name
        self.type = type
        self.aliases = aliases
        self.primaryCurrencyCodeRaw = type.hasPrimaryCurrency ? primaryCurrencyCode : nil
    }
}
