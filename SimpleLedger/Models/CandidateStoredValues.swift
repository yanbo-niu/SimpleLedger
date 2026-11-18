import Foundation

// Exact strings stored in SwiftData by PendingCandidateGroup.stateRaw and the
// validationStatusRaw columns of groups and candidates. Phones already hold
// these values: never rename or change them, only add new ones.

/// PendingCandidateGroup.stateRaw.
enum CandidateGroupState {
    static let pending = "pending"
    static let approved = "approved"
    static let completedWithoutPosting = "completedWithoutPosting"
}

/// validationStatusRaw of PendingCandidateGroup and PendingTransactionCandidate.
enum CandidateValidationState {
    static let needsReview = "needsReview"
    static let awaitingConfirmation = "awaitingConfirmation"
    static let all = [needsReview, awaitingConfirmation]
}
