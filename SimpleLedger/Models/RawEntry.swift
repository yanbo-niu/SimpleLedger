import Foundation
import SwiftData

/// Stable storage values. Processing and retry workflows belong to later stages.
enum RawEntryStatus: String, Codable, CaseIterable {
    case notTranscribed
    case processing
    case needsReview
    case succeeded
    case failed
}

/// An original memo, independent of any financial transaction or calculation.
@Model
final class RawEntry {
    @Attribute(.unique) private(set) var id: UUID
    private(set) var originalText: String

    /// Full creation instant, never normalized to a day or changed by processing.
    /// Future relative-date parsing must interpret it in Asia/Singapore.
    private(set) var createdAt: Date

    var status: RawEntryStatus
    /// Value IDs, not cascading relationships. Removing a transaction must not
    /// remove its source memo; association workflows are implemented separately.
    var linkedTransactionIDs: [UUID]
    var errorMessage: String?
    /// Future write workflows must update this together with processing metadata.
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        originalText: String,
        createdAt: Date = .now,
        status: RawEntryStatus = .notTranscribed,
        linkedTransactionIDs: [UUID] = [],
        errorMessage: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.originalText = originalText
        self.createdAt = createdAt
        self.status = status
        self.linkedTransactionIDs = linkedTransactionIDs
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt ?? createdAt
    }
}
