import Foundation

/// A transient editing row. Its identity is not a financial/account identity.
struct ManualMovementDraft: Codable, Identifiable, Equatable {
    var id = UUID()
    var accountID: UUID?
    var amountText = ""

    init(accountID: UUID? = nil, amountText: String = "") {
        self.accountID = accountID
        self.amountText = amountText
    }

    init(_ movement: AccountMovement) {
        accountID = movement.accountID
        amountText = Money.formatted(movement.deltaCents)
    }

    func movement() throws -> AccountMovement {
        guard let accountID else { throw ManualTransactionError.missingMovementAccount }
        return AccountMovement(accountID: accountID, deltaCents: try Money.parseSigned(amountText))
    }
}
