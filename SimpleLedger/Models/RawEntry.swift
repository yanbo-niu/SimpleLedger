import Foundation
import SwiftData

/// Stable legacy storage values. In particular, succeeded is transcription
/// history, NOT a candidate approval receipt. Approval evidence lives only in
/// PendingCandidateGroup's receipt, never inferred from this enum or links.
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
    /// AI relative dates ("今天"/"昨天") are interpreted from it in Asia/Singapore.
    private(set) var createdAt: Date

    var status: RawEntryStatus
    /// Historical value IDs, not cascading relationships or a list of live rows.
    /// Never remove an ID just because its transaction was deleted: that must
    /// not make the original eligible for publishing the same transaction again.
    var linkedTransactionIDs: [UUID]
    var errorMessage: String?
    /// Every write workflow updates this together with processing metadata.
    var updatedAt: Date

    /// Optional additive claim token. A stale processing claim is recovered
    /// locally; it is never permission to send this memo automatically.
    var transcriptionAttemptID: UUID?
    /// 3.0: the user's location when the memo was saved; transcription uses
    /// it, not the setting at transcription time. nil: Singapore.
    var locationCodeRaw: String?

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

    /// 3.8: only `RawEntryTextEditor` calls this, after checking the memo is
    /// still untranscribed. An earlier failure was about the old text.
    func replaceText(_ text: String, now: Date) {
        originalText = text
        status = .notTranscribed
        errorMessage = nil
        updatedAt = now
    }
}
