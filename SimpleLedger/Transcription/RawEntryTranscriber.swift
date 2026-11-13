import Foundation
import Observation
import SwiftData

enum TranscriptionError: LocalizedError, Equatable {
    case persistenceFailed
    case sourceChanged
    case invalidStoredCandidate

    var errorDescription: String? {
        switch self {
        case .persistenceFailed: "本机处理结果暂时无法确认，原文已保留。请重新读取历史记录，再主动重试未完成项。"
        case .sourceChanged: "记录状态或来源已变化，本次结果未保存，请重新查看历史记录。"
        case .invalidStoredCandidate: "无法完整读取待确认候选，原数据已保留，请稍后重试读取。"
        }
    }
}

/// The only production bridge from a user's selection to the parser. It writes
/// raw processing metadata and independent pending drafts, never formal money.
@MainActor
@Observable
final class RawEntryTranscriber {
    typealias Parse = @MainActor (RawEntrySourceSnapshot, [ParsingAccount], String) async throws -> ParsedCandidateGroup
    typealias ParseWithPreferences = @MainActor (RawEntrySourceSnapshot, [ParsingAccount], String, [PaymentPreferenceSummary]) async throws -> ParsedCandidateGroup

    private(set) var isProcessing = false
    private(set) var completedCount = 0
    private(set) var totalCount = 0
    private(set) var message: String?

    private let parse: ParseWithPreferences
    private let paymentMemory: PaymentPreferenceStore
    private let modelID: () -> String?
    private let persist: (ModelContext) throws -> Void
    private let summaries: CandidateSummaryStore
    private var runID: UUID?
    private var currentRequest: Task<ParsedCandidateGroup, Error>?
    private var currentClaim: Claim?
    // A local reader/recovery must not steal another live screen's request.
    private static var activeAttempts: Set<UUID> = []

    private struct Claim {
        let source: RawEntrySourceSnapshot
        let token: UUID
        let container: ModelContainer
    }

    init(parse: Parse? = nil,
         modelID: (() -> String?)? = nil,
         persist: @escaping (ModelContext) throws -> Void = { try $0.save() },
         paymentMemory: PaymentPreferenceStore? = nil,
         parseWithPreferences: ParseWithPreferences? = nil,
         summaries: CandidateSummaryStore? = nil) {
        if let parseWithPreferences {
            self.parse = parseWithPreferences
        } else if let parse {
            self.parse = { source, accounts, model, _ in try await parse(source, accounts, model) }
        } else {
            let parser = OpenAITransactionParser()
            // The provider saved in Settings; its own Keychain item supplies the key.
            self.parse = { source, accounts, model, preferences in
                try await parser.parse(source: source, accounts: accounts, modelID: model,
                                       provider: AIProvider.saved(), preferences: preferences)
            }
        }
        self.paymentMemory = paymentMemory ?? PaymentPreferenceStore()
        self.modelID = modelID ?? { AIProvider.saved().savedModel() }
        self.persist = persist
        self.summaries = summaries ?? .shared
    }

    /// Invoked only by a button. The stable selected IDs are frozen for this run;
    /// each source commits independently, so one failure preserves prior success.
    func transcribe(ids: Set<UUID>, in container: ModelContainer) async {
        guard !isProcessing, !ids.isEmpty else { return }
        let run = UUID()
        runID = run
        isProcessing = true
        completedCount = 0
        totalCount = ids.count
        message = nil
        var saved = 0, failed = 0, skipped = 0
        var persistenceFailed = false
        var memoryUnavailable = false
        defer {
            if runID == run {
                runID = nil
                isProcessing = false
                currentRequest = nil
                currentClaim = nil
            }
        }

        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard runID == run, !Task.isCancelled else { break }
            let claim: Claim
            do {
                guard let value = try self.claim(id, in: container) else {
                    skipped += 1
                    completedCount += 1
                    continue
                }
                claim = value
                currentClaim = claim
                Self.activeAttempts.insert(claim.token)
            } catch {
                failed += 1
                persistenceFailed = true
                completedCount += 1
                message = Self.safeMessage(error)
                continue
            }

            do {
                guard let model = modelID(), AIProvider.isValidModelID(model) else {
                    throw ParsingError.unsupportedModel
                }
                let accounts = try Self.accounts(in: container)
                let preferences: [PaymentPreferenceSummary]
                do { preferences = try paymentMemory.summaries(in: container, accounts: accounts) }
                catch {
                    // Memory is optional. A failed read cannot silently use old
                    // cached habits or prevent general semantic transcription.
                    preferences = []
                    memoryUnavailable = true
                }
                let parse = self.parse
                let source = claim.source
                let request = Task { try await parse(source, accounts, model, preferences) }
                currentRequest = request
                let result = try await withTaskCancellationHandler {
                    try await request.value
                } onCancel: {
                    request.cancel()
                }
                try Task.checkCancellation()
                guard runID == run else { throw ParsingError.cancelled }
                try save(result, for: claim)
                saved += 1
            } catch {
                failed += 1
                do {
                    try recordFailure(Self.safeMessage(error), for: claim)
                } catch {
                    persistenceFailed = true
                    message = TranscriptionError.persistenceFailed.errorDescription
                }
            }
            Self.activeAttempts.remove(claim.token)
            guard runID == run else { break }
            currentClaim = nil
            currentRequest = nil
            completedCount += 1
            if Task.isCancelled { break }
        }
        guard runID == run else { return }
        let summary = "已保存 \(saved) 组待确认候选，失败 \(failed) 条，跳过 \(skipped) 条。尚未入账。"
        message = persistenceFailed ? summary + "\n本机保存失败；部分状态可能仍显示处理中，请重试读取以恢复。原文已保留。" : summary
        if memoryUnavailable { message = (message ?? summary) + "\n支付习惯暂时无法读取，相关转录仅使用原文和当前账户信息。" }
    }

    /// Invalidates ownership before a slow/cancel-insensitive response returns.
    /// The failure write is local and never schedules another parser request.
    func cancel() {
        guard isProcessing else { return }
        runID = nil
        currentRequest?.cancel()
        currentRequest = nil
        var persistenceFailed = false
        if let claim = currentClaim {
            do { try recordFailure(ParsingError.cancelled.errorDescription!, for: claim) }
            catch { persistenceFailed = true }
            Self.activeAttempts.remove(claim.token)
        }
        currentClaim = nil
        isProcessing = false
        message = persistenceFailed ? TranscriptionError.persistenceFailed.errorDescription
            : "已停止转录；已保存的候选保留，其余原文不会自动重试。"
    }

    /// History reopening reconciles stale metadata from committed local evidence.
    /// A saved group wins over a stale claim. This routine never reads a key or
    /// invokes the parser or changes text, original time, or formal transactions.
    @discardableResult
    static func recoverInterrupted(in container: ModelContainer) throws -> Int {
        let report = try WorkflowRecovery.recover(in: container, activeAttemptIDs: activeAttempts)
        guard report.failedSourceIDs.isEmpty else { throw TranscriptionError.persistenceFailed }
        return report.recoveredSourceIDs.count
    }

    private func claim(_ id: UUID, in container: ModelContainer) throws -> Claim? {
        // This call itself is explicit user intent. Reconcile only the selected
        // source locally; recovery never schedules a request on its own.
        let report = try WorkflowRecovery.recover(in: container, activeAttemptIDs: Self.activeAttempts, sourceIDs: [id])
        guard report.failedSourceIDs.isEmpty else { throw TranscriptionError.persistenceFailed }
        let context = Self.context(in: container)
        var token: UUID?
        do {
            guard let entry = try Self.entry(id, in: context),
                  entry.status == .notTranscribed || entry.status == .failed,
                  entry.linkedTransactionIDs.isEmpty, entry.transcriptionAttemptID == nil,
                  try !Self.hasGroup(sourceID: id, in: context),
                  try !Self.hasCandidate(sourceID: id, in: context),
                  try !Self.hasFormalSource(sourceID: id, in: context) else { return nil }
            let result = Claim(source: RawEntrySourceSnapshot(entry), token: UUID(), container: container)
            token = result.token
            Self.activeAttempts.insert(result.token)
            entry.status = .processing
            entry.transcriptionAttemptID = result.token
            entry.errorMessage = nil
            entry.updatedAt = .now
            try persist(context)
            return result
        } catch {
            context.rollback()
            if let token { Self.activeAttempts.remove(token) }
            throw TranscriptionError.persistenceFailed
        }
    }

    private func save(_ parsed: ParsedCandidateGroup, for claim: Claim) throws {
        let context = Self.context(in: claim.container)
        do {
            guard let entry = try Self.entry(claim.source.id, in: context),
                  entry.status == .processing, entry.transcriptionAttemptID == claim.token,
                  RawEntrySourceSnapshot(entry) == claim.source,
                  entry.linkedTransactionIDs.isEmpty,
                  try !Self.hasGroup(sourceID: entry.id, in: context),
                  try !Self.hasCandidate(sourceID: entry.id, in: context),
                  try !Self.hasFormalSource(sourceID: entry.id, in: context) else {
                throw TranscriptionError.sourceChanged
            }
            // Recheck safety and current account references at the persistence
            // boundary; valid but incomplete fields remain nil and pending.
            let accounts = try context.fetch(FetchDescriptor<SGDAccount>()).map { ParsingAccount($0) }
            let safe = try PendingCandidateSafety.validate(parsed, source: claim.source, accounts: accounts)
            let existingGroups = try context.fetch(FetchDescriptor<PendingCandidateGroup>())
            let existingCandidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>())
            guard !existingGroups.contains(where: { $0.id == safe.id }),
                  Set(existingCandidates.map(\.id)).isDisjoint(with: safe.candidates.map(\.id)) else {
                throw ParsingError.invalidCandidate
            }
            context.insert(PendingCandidateGroup(parsed: safe))
            for (position, candidate) in safe.candidates.enumerated() {
                context.insert(PendingTransactionCandidate(parsed: candidate, groupID: safe.id,
                                                          sourceRawEntryID: entry.id, position: position))
            }
            entry.status = .needsReview
            entry.errorMessage = nil
            entry.transcriptionAttemptID = nil
            entry.updatedAt = .now
            try persist(context)
            summaries.save(safe.summary, for: safe.id)
        } catch {
            context.rollback()
            // A commit may have succeeded even if its acknowledgement was lost.
            // Inspect committed storage before reporting failure or retrying.
            if let committed = try? PendingCandidateReader.load(sourceID: claim.source.id, in: claim.container),
               committed.id == parsed.id, committed.source == claim.source {
                summaries.save(parsed.summary, for: parsed.id)
                return
            }
            if let known = error as? ParsingError { throw known }
            if let known = error as? TranscriptionError { throw known }
            throw TranscriptionError.persistenceFailed
        }
    }

    private func recordFailure(_ message: String, for claim: Claim) throws {
        let context = Self.context(in: claim.container)
        do {
            guard let entry = try Self.entry(claim.source.id, in: context),
                  entry.status == .processing, entry.transcriptionAttemptID == claim.token else { return }
            // A pre-existing or externally completed result must never be
            // reset to retryable by a late failure.
            if try Self.hasGroup(sourceID: entry.id, in: context)
                || Self.hasCandidate(sourceID: entry.id, in: context)
                || Self.hasFormalSource(sourceID: entry.id, in: context)
                || !entry.linkedTransactionIDs.isEmpty {
                let report = try WorkflowRecovery.recover(in: claim.container,
                    activeAttemptIDs: Self.activeAttempts.subtracting([claim.token]), sourceIDs: [entry.id], persist: persist)
                guard report.failedSourceIDs.isEmpty else { throw TranscriptionError.persistenceFailed }
                return
            }
            entry.status = .failed
            entry.errorMessage = message
            entry.transcriptionAttemptID = nil
            entry.updatedAt = .now
            try persist(context)
        } catch {
            context.rollback()
            throw TranscriptionError.persistenceFailed
        }
    }

    private static func safeMessage(_ error: Error) -> String {
        if error is CancellationError { return ParsingError.cancelled.errorDescription! }
        return (error as? ParsingError)?.errorDescription
            ?? (error as? TranscriptionError)?.errorDescription
            ?? ParsingError.requestFailed.errorDescription!
    }

    private static func context(in container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private static func entry(_ id: UUID, in context: ModelContext) throws -> RawEntry? {
        var descriptor = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func hasGroup(sourceID: UUID, in context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private static func hasFormalSource(sourceID: UUID, in context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private static func hasCandidate(sourceID: UUID, in context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private static func accounts(in container: ModelContainer) throws -> [ParsingAccount] {
        let context = context(in: container)
        return try context.fetch(FetchDescriptor<SGDAccount>()).map { ParsingAccount($0) }
    }
}
