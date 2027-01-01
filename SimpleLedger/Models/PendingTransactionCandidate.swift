import Foundation
import SwiftData

/// Nullable suggestions are stored separately from approved financial records.
/// Two explicit slots preserve unresolved account/amount values without zeroes.
@Model
final class PendingTransactionCandidate {
    @Attribute(.unique) private(set) var id: UUID
    private(set) var groupID: UUID
    private(set) var sourceRawEntryID: UUID
    var position: Int
    var formatVersion: Int
    var transactionDate: Date?
    var typeRaw: String?
    var categoryRaw: String?
    var transactionDescription: String
    var actualAmountCents: Int64?
    var amountBasisRaw: String
    var paymentMethodRaw: String?
    var movementCount: Int
    var firstAccountID: UUID?
    var firstDeltaCents: Int64?
    var secondAccountID: UUID?
    var secondDeltaCents: Int64?
    var merchantOrLocation: String?
    var notes: String?
    var sourceExcerpt: String
    var ambiguities: [String]
    var validationStatusRaw: String
    /// Retained history of questions explicitly resolved while editing a draft.
    var resolvedAmbiguities: [String]?
    /// Optional additions preserve all pre-enhancement stores. The baseline
    /// tracks account choices only; evidence is written with explicit approval.
    var originalPaymentSelection: String?
    var paymentPreferenceData: Data?
    /// 3.0: currency of the suggested amounts. nil: SGD.
    var currencyCodeRaw: String?
    /// 3.0 提示词 1.0 (schema V3): an exchange's receiving end (second movement)
    /// in another currency. nil: the same currency as `currencyCodeRaw`. 3.2
    /// (no schema change): on a personal expense or income with one account
    /// change, that change's currency (the account's own currency).
    var secondCurrencyCodeRaw: String?

    init(parsed: ParsedTransactionCandidate, groupID: UUID, sourceRawEntryID: UUID, position: Int) {
        id = parsed.id
        self.groupID = groupID
        self.sourceRawEntryID = sourceRawEntryID
        self.position = position
        formatVersion = 1
        transactionDate = parsed.transactionDate
        typeRaw = parsed.type?.rawValue
        categoryRaw = parsed.category?.rawValue
        transactionDescription = parsed.transactionDescription
        actualAmountCents = parsed.actualAmountCents
        amountBasisRaw = parsed.amountBasis.rawValue
        paymentMethodRaw = parsed.paymentMethod?.rawValue
        movementCount = parsed.movements.count
        firstAccountID = parsed.movements.first?.accountID
        firstDeltaCents = parsed.movements.first?.deltaCents
        secondAccountID = parsed.movements.count > 1 ? parsed.movements[1].accountID : nil
        secondDeltaCents = parsed.movements.count > 1 ? parsed.movements[1].deltaCents : nil
        merchantOrLocation = parsed.merchantOrLocation
        notes = parsed.notes
        sourceExcerpt = parsed.sourceExcerpt
        ambiguities = parsed.ambiguities
        currencyCodeRaw = parsed.currency
        secondCurrencyCodeRaw = parsed.secondCurrency
        originalPaymentSelection = PaymentPreferenceStore.selectionSignature(
            paymentMethod: parsed.paymentMethod, movements: parsed.movements)
        paymentPreferenceData = nil
        switch parsed.validationStatus {
        case .needsReview: validationStatusRaw = CandidateValidationState.needsReview
        case .awaitingConfirmation: validationStatusRaw = CandidateValidationState.awaitingConfirmation
        }
    }

    func snapshot() throws -> ParsedTransactionCandidate {
        guard formatVersion == 1, (0...2).contains(movementCount),
              typeRaw == nil || typeRaw.flatMap(TransactionType.init(rawValue:)) != nil,
              categoryRaw == nil || categoryRaw.flatMap(TransactionCategory.init(rawValue:)) != nil,
              paymentMethodRaw == nil || paymentMethodRaw.flatMap(PaymentMethod.init(rawValue:)) != nil,
              let basis = CandidateAmountBasis(rawValue: amountBasisRaw),
              currencyCodeRaw == nil || CurrencyTable.currency(currencyCodeRaw!) != nil
                  || OutsideCurrencyTable.contains(currencyCodeRaw),
              secondCurrencyCodeRaw == nil || (currencyCodeRaw != nil
                  && (movementCount == 2 || (movementCount == 1 && (typeRaw == TransactionType.personalExpense.rawValue
                      || typeRaw == TransactionType.personalIncome.rawValue)))
                  && CurrencyTable.currency(secondCurrencyCodeRaw!) != nil),
              CandidateValidationState.all.contains(validationStatusRaw),
              movementCount >= 1 || (firstAccountID == nil && firstDeltaCents == nil),
              movementCount == 2 || (secondAccountID == nil && secondDeltaCents == nil) else {
            throw TranscriptionError.invalidStoredCandidate
        }
        var movements: [ParsedAccountMovement] = []
        if movementCount > 0 { movements.append(ParsedAccountMovement(accountID: firstAccountID, deltaCents: firstDeltaCents)) }
        if movementCount > 1 { movements.append(ParsedAccountMovement(accountID: secondAccountID, deltaCents: secondDeltaCents)) }
        return ParsedTransactionCandidate(
            id: id, transactionDate: transactionDate, type: typeRaw.flatMap(TransactionType.init(rawValue:)),
            category: categoryRaw.flatMap(TransactionCategory.init(rawValue:)),
            transactionDescription: transactionDescription, actualAmountCents: actualAmountCents,
            amountBasis: basis, paymentMethod: paymentMethodRaw.flatMap(PaymentMethod.init(rawValue:)),
            movements: movements, merchantOrLocation: merchantOrLocation, notes: notes,
            sourceExcerpt: sourceExcerpt, ambiguities: ambiguities,
            currency: currencyCodeRaw, secondCurrency: secondCurrencyCodeRaw)
    }
}
