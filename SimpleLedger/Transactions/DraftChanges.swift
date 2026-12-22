import Foundation

/// What a form's draft holds, for telling whether closing it loses anything.
/// `typedText`: only what was typed. `editState`: every choice as well, for
/// comparing a saved record's draft with how it opened.
extension ManualTransactionDraft {
    var typedText: [String] {
        ([amountText, actualChargeText, description, merchantOrLocation, notes] + movementDrafts.map(\.amountText))
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var editState: [String] {
        [amountText, actualChargeText, description, merchantOrLocation, notes, "\(date)", type.rawValue,
         category.rawValue, currency, "\(accountSelection)"]
            + movementDrafts.map { "\(String(describing: $0.accountID)) \($0.amountText)" }
    }
}

extension ExchangeDraft {
    var typedText: [String] {
        [from.amountText, to.amountText, notes].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

extension CandidateEditDraft {
    var editState: [String] {
        [actualAmountText, description, merchantOrLocation, notes, "\(String(describing: date))",
         type?.rawValue ?? "", category?.rawValue ?? "", currency ?? "", "\(resolvesAmbiguities)"]
            + movementDrafts.map { "\(String(describing: $0.accountID)) \($0.amountText)" }
    }
}

extension NoteEntry {
    var hasTypedText: Bool { !draft.typedText.isEmpty || !exchange.typedText.isEmpty }
}
