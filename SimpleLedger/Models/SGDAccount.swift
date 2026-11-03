import Foundation
import SwiftData

/// Stable storage identifiers for real SGD balances, not payment methods.
/// Neither RMB payment nor an unspecified account is a tracked account type.
enum SGDAccountType: String, Codable, CaseIterable {
    case bank
    case cash
    case transportCard
    case other

    var displayName: String {
        switch self {
        case .bank: "银行卡"
        case .cash: "现金"
        case .transportCard: "交通卡"
        case .other: "其他 SGD 账户"
        }
    }
}

/// A user-created SGD account. Adding this independent entity does not assign
/// legacy transactions, create movements, or change any existing ledger row.
@Model
final class SGDAccount {
    /// Future movements reference this ID, never a mutable name or alias.
    @Attribute(.unique) private(set) var id: UUID
    var name: String
    var type: SGDAccountType
    /// No aliases is represented by an empty collection. Names and aliases are
    /// not unique: matching ambiguous user text belongs to the later workflow.
    var aliases: [String]

    /// Exact signed SGD cents, including zero or an opening overdraft. This is
    /// only the opening amount, not a cached balance or personal income.
    /// Future balance calculation adds validated formal transaction movements
    /// with checked integer arithmetic; it must never accumulate into this field.
    var initialBalanceCents: Int64

    /// Fixed by the model; callers cannot configure an RMB account or balance.
    var currencyCode: String { "SGD" }

    init(
        id: UUID = UUID(),
        name: String,
        type: SGDAccountType,
        aliases: [String] = [],
        initialBalanceCents: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.aliases = aliases
        self.initialBalanceCents = initialBalanceCents
    }
}
