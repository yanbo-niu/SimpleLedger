import Foundation
import SwiftData

/// Stable legacy storage values. In particular, succeeded is transcription
/// history, NOT a candidate approval receipt. Later workflows must store their
/// own durable approval evidence rather than infer it from this enum or links.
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
    /// Historical value IDs, not cascading relationships or a list of live rows.
    /// Never remove an ID just because its transaction was deleted: that must
    /// not make the original eligible for publishing the same transaction again.
    var linkedTransactionIDs: [UUID]
    var errorMessage: String?
    /// Future write workflows must update this together with processing metadata.
    var updatedAt: Date

    /// Optional additive claim token. A stale processing claim is recovered
    /// locally; it is never permission to send this memo automatically.
    var transcriptionAttemptID: UUID?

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
        self.transcriptionAttemptID = nil
    }
}
