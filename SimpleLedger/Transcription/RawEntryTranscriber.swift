import Foundation
import Observation
import SwiftData

enum TranscriptionError: LocalizedError, Equatable {
    case persistenceFailed
    case sourceChanged
    case invalidStoredCandidate

    /// Message in the current language, for the screen.
    var errorDescription: String? { String(localized: resource) }

    /// The Chinese message written to RawEntry.errorMessage; AppText.display
    /// shows it in the current language.
    var storedMessage: String { AppText.stored(resource) }

    private var resource: LocalizedStringResource {
        switch self {
        case .persistenceFailed: "本机处理结果暂时无法确认，原文已保留。请重新读取历史记录，再重试未完成项。"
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
    private var currentRequests: [UUID: Task<ParsedCandidateGroup, Error>] = [:]
    private var currentClaims: [UUID: Claim] = [:]
    // A local reader/recovery must not steal another live screen's request.
    private static var activeAttempts: Set<UUID> = []
    // Requests the system background session is still running, possibly from
    // an earlier process (2.7). Recovery must not mark them interrupted.
    private static var liveBackgroundTokens: Set<UUID> = []

    fileprivate struct Claim {
        /// What is sent: the note, or (3.15) a note with its replies as one.
        let source: RawEntrySourceSnapshot
        /// The notes it stands for, the original first.
        let notes: [RawEntrySourceSnapshot]
        let token: UUID
        let container: ModelContainer
    }

    init(parse: Parse? = nil,
         modelID: (() -> String?)? = nil,
         persist: @escaping (ModelContext) throws -> Void = { try $0.save() },
         paymentMemory: PaymentPreferenceStore? = nil,
         parseWithPreferences: ParseWithPreferences? = nil,
         summaries: CandidateSummaryStore? = nil,
         concurrency: Int = 1,
         tracksBatch: Bool = false) {
        self.concurrencyOverride = max(1, concurrency)
        self.tracksBatchOverride = tracksBatch
        if let parseWithPreferences {
            self.parse = parseWithPreferences
        } else if let parse {
            self.parse = { source, accounts, model, _ in try await parse(source, accounts, model) }
        } else {
            let parser = AITransactionParser()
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

    /// Production instance shared by every screen, so leaving the history page
    /// or the app never stops a run (2.7). All selected requests are handed to
    /// the system at once; the background session limits parallel connections.
    static let shared = RawEntryTranscriber(concurrency: 64, tracksBatch: true)
    /// Posted after a result delivered to a relaunched app was handled.
    static let deliveryHandled = Notification.Name("SimpleLedger.transcriptionDeliveryHandled")

    private let foregroundGuard = TranscriptionForegroundGuard()

    @ObservationIgnored private var concurrencyOverride: Int?
    @ObservationIgnored private var tracksBatchOverride = false

    /// Invoked only by a button. The stable selected IDs are frozen for this run;
    /// each source commits independently, so one failure preserves prior success.
    /// The default instance handles one source at a time; the shared production
    /// instance submits every selected source at once.
    func transcribe(ids: Set<UUID>, in container: ModelContainer) async {
        guard !isProcessing, !ids.isEmpty else { return }
        let run = UUID()
        runID = run
        isProcessing = true
        completedCount = 0
        totalCount = ids.count
        message = nil
        saved = 0; failed = 0; skipped = 0
        runPersistenceFailed = false
        runMemoryUnavailable = false
        // 3.15: a note and its replies are one request.
        let links = LinkedNotes.replies(in: container)
        let open = links.isEmpty ? [] : Self.openNotes(in: container)
        let ids = LinkedNotes.expanded(ids, replies: links, open: open)
        totalCount = ids.count
        let all = ids.sorted(by: { $0.uuidString < $1.uuidString })
        let ordered = all.filter { LinkedNotes.root(of: $0, replies: links, open: open) == $0 }
        if tracksBatchOverride {
            TranscriptionBatchStore.begin(sourceIDs: all)
            TranscriptionCompletionNotifier.requestPermissionIfNeeded()
            foregroundGuard.begin()
        }
        defer {
            if runID == run {
                runID = nil
                isProcessing = false
                currentRequests = [:]
                currentClaims = [:]
            }
            if tracksBatchOverride { foregroundGuard.end() }
        }

        let width = min(concurrencyOverride ?? 1, ordered.count)
        await withTaskGroup(of: Void.self) { @MainActor group in
            var next = 0
            var started = 0
            while next < ordered.count {
                if started >= width {
                    // Wait for one source to finish before claiming another.
                    _ = await group.next()
                    started -= 1
                }
                guard runID == run, !Task.isCancelled else { break }
                let id = ordered[next]
                next += 1
                started += 1
                group.addTask { @MainActor in await self.process(id, run: run, in: container) }
            }
            await group.waitForAll()
        }
        guard runID == run else { return }
        // 3.3: short enough for one line on the smallest iPhone; zero counts are left out.
        var parts: [String] = []
        if saved > 0 { parts.append(String(localized: "\(saved) 条已转录，待确认")) }
        if failed > 0 { parts.append(String(localized: "\(failed) 条失败")) }
        if skipped > 0 { parts.append(String(localized: "\(skipped) 条已跳过")) }
        var lines = [parts.isEmpty ? String(localized: "没有转录任何原文。")
                     : parts.joined(separator: String(localized: "；")) + String(localized: "。尚未入账。")]
        if runPersistenceFailed { lines.append(String(localized: "本机保存失败；部分状态可能仍显示处理中，请重试读取以恢复。原文已保留。")) }
        if runMemoryUnavailable { lines.append(String(localized: "支付习惯暂时无法读取，相关转录仅使用原文和当前账户信息。")) }
        message = lines.joined(separator: "\n")
    }

    @ObservationIgnored private var saved = 0
    @ObservationIgnored private var failed = 0
    @ObservationIgnored private var skipped = 0
    @ObservationIgnored private var runPersistenceFailed = false
    @ObservationIgnored private var runMemoryUnavailable = false

    private func process(_ id: UUID, run: UUID, in container: ModelContainer) async {
        guard runID == run, !Task.isCancelled else { return }
        let claim: Claim
        var noteCount = 1
        do {
            guard let value = try self.claim(id, in: container) else {
                skipped += 1
                completedCount += 1
                return
            }
            claim = value
            noteCount = claim.notes.count
            currentClaims[claim.token] = claim
            Self.activeAttempts.insert(claim.token)
        } catch {
            failed += 1
            runPersistenceFailed = true
            completedCount += 1
            message = Self.safeMessage(error)
            return
        }

        do {
            guard let model = modelID(), AIProvider.saved().isValidModel(model) else {
                throw ParsingError.unsupportedModel
            }
            let accounts = try Self.accounts(in: container)
            let preferences: [PaymentPreferenceSummary]
            do { preferences = try paymentMemory.summaries(in: container, accounts: accounts) }
            catch {
                // Memory is optional. A failed read cannot silently use old
                // cached habits or prevent general semantic transcription.
                preferences = []
                runMemoryUnavailable = true
            }
            let parse = self.parse
            let source = claim.source
            let attempt = BackgroundTranscriptionTag.Attempt(sourceID: source.id, token: claim.token,
                                                             provider: AIProvider.saved().rawValue)
            let request = Task {
                try await BackgroundTranscriptionTag.$current.withValue(attempt) {
                    try await parse(source, accounts, model, preferences)
                }
            }
            currentRequests[claim.token] = request
            let result = try await withTaskCancellationHandler {
                try await request.value
            } onCancel: {
                request.cancel()
            }
            try Task.checkCancellation()
            guard runID == run else { throw ParsingError.cancelled }
            try save(result, for: claim)
            saved += noteCount
        } catch {
            failed += noteCount
            do {
                try recordFailure(Self.storedMessage(error), for: claim)
            } catch {
                runPersistenceFailed = true
                message = TranscriptionError.persistenceFailed.errorDescription
            }
        }
        Self.activeAttempts.remove(claim.token)
        BackgroundTranscriptionSession.shared.acknowledgeDelivery(token: claim.token)
        guard runID == run else { return }
        currentClaims[claim.token] = nil
        currentRequests[claim.token] = nil
        completedCount += noteCount
        if tracksBatchOverride { TranscriptionBatchStore.finishIfDone(in: container) }
    }

    /// Invalidates ownership before a slow/cancel-insensitive response returns.
    /// The failure write is local and never schedules another parser request.
    func cancel() {
        guard isProcessing else { return }
        runID = nil
        for request in currentRequests.values { request.cancel() }
        currentRequests = [:]
        var persistenceFailed = false
        var container: ModelContainer?
        for claim in currentClaims.values {
            container = claim.container
            do { try recordFailure(ParsingError.cancelled.storedMessage, for: claim) }
            catch { persistenceFailed = true }
            Self.activeAttempts.remove(claim.token)
        }
        currentClaims = [:]
        isProcessing = false
        if tracksBatchOverride {
            foregroundGuard.end()
            if let container { TranscriptionBatchStore.finishIfDone(in: container, notify: false) }
        }
        message = persistenceFailed ? TranscriptionError.persistenceFailed.errorDescription
            : String(localized: "已停止转录。已保存的候选会保留，其余原文不会自动重试。")
    }

    /// History reopening reconciles stale metadata from committed local evidence.
    /// A saved group wins over a stale claim. This routine never reads a key or
    /// invokes the parser or changes text, original time, or formal transactions.
    @discardableResult
    static func recoverInterrupted(in container: ModelContainer) throws -> Int {
        let report = try WorkflowRecovery.recover(in: container,
                                                  activeAttemptIDs: activeAttempts.union(liveBackgroundTokens))
        guard report.failedSourceIDs.isEmpty else { throw TranscriptionError.persistenceFailed }
        return report.recoveredSourceIDs.count
    }

    /// Reads which requests the system is still running. Call before recovery
    /// at launch or when returning to the foreground.
    static func refreshLiveBackgroundTokens() async {
        guard BackgroundTranscriptionSession.shared.isActive else { return }
        liveBackgroundTokens = await BackgroundTranscriptionSession.shared.liveTokens()
    }

    /// A result the system delivered after the app process that sent it was
    /// terminated (not by the user). It is saved only if the raw entry is still
    /// waiting for exactly this attempt, so repeated or late deliveries cannot
    /// create a second candidate group. It never posts formal transactions.
    static func completeDelivered(_ tag: BackgroundTranscriptionTag,
                                  result: Result<(Data, URLResponse), Error>, in container: ModelContainer) {
        defer {
            liveBackgroundTokens.remove(tag.token)
            BackgroundTranscriptionSession.shared.acknowledgeDelivery(token: tag.token)
            TranscriptionBatchStore.finishIfDone(in: container)
            NotificationCenter.default.post(name: Self.deliveryHandled, object: nil)
        }
        guard !activeAttempts.contains(tag.token),
              let entry = try? Self.entry(tag.sourceID, in: Self.context(in: container)),
              entry.status == .processing, entry.transcriptionAttemptID == tag.token else { return }
        // 3.15: the replies sent with it carry the same token.
        let together = (try? Self.entries(claimedWith: tag.token, in: Self.context(in: container))) ?? [entry]
        let notes = LinkedNotes.sorted(together, first: entry.id).map { RawEntrySourceSnapshot($0) }
        let claim = Claim(source: RawEntrySourceSnapshot(thread: notes, replies: [:]), notes: notes,
                          token: tag.token, container: container)
        let persist: (ModelContext) throws -> Void = { try $0.save() }
        do {
            let (data, response) = try result.get()
            let accounts = try Self.accounts(in: container)
            let provider = AIProvider(rawValue: tag.provider) ?? .openAI
            let parsed = try AITransactionParser.interpret(data: data, response: response, provider: provider,
                                                           endpoint: provider.parsingEndpoint(),
                                                           source: claim.source, accounts: accounts)
            try Self.save(parsed, for: claim, persist: persist, summaries: .shared)
        } catch {
            let parsing = AITransactionParser.parsingError(from: error)
            // A request the system cancelled (app force quit) is unfinished, not failed.
            let text = parsing == .cancelled ? WorkflowRecovery.interruptedMessage
                : parsing.storedMessage
            try? Self.recordFailure(text, for: claim, persist: persist)
        }
    }

    private func claim(_ id: UUID, in container: ModelContainer) throws -> Claim? {
        // This call itself is explicit user intent. Reconcile only the selected
        // source locally; recovery never schedules a request on its own.
        let links = LinkedNotes.replies(in: container)
        let linked = LinkedNotes.expanded([id], replies: links, open: Self.openNotes(in: container))
        let report = try WorkflowRecovery.recover(in: container, activeAttemptIDs: Self.activeAttempts.union(Self.liveBackgroundTokens), sourceIDs: linked)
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
            let thread = try LinkedNotes.thread(of: id, replies: links, in: context)
            guard thread.first?.id == id else { return nil }
            let notes = thread.map { RawEntrySourceSnapshot($0) }
            let result = Claim(source: RawEntrySourceSnapshot(thread: notes, replies: links), notes: notes,
                               token: UUID(), container: container)
            token = result.token
            Self.activeAttempts.insert(result.token)
            for entry in thread {
                entry.status = .processing
                entry.transcriptionAttemptID = result.token
                entry.errorMessage = nil
                entry.updatedAt = .now
            }
            try persist(context)
            return result
        } catch {
            context.rollback()
            if let token { Self.activeAttempts.remove(token) }
            throw TranscriptionError.persistenceFailed
        }
    }

    private func save(_ parsed: ParsedCandidateGroup, for claim: Claim) throws {
        try Self.save(parsed, for: claim, persist: persist, summaries: summaries)
    }

    private static func save(_ parsed: ParsedCandidateGroup, for claim: Claim,
                             persist: (ModelContext) throws -> Void, summaries: CandidateSummaryStore) throws {
        let context = Self.context(in: claim.container)
        do {
            guard let entry = try Self.entry(claim.source.id, in: context),
                  entry.status == .processing, entry.transcriptionAttemptID == claim.token,
                  RawEntrySourceSnapshot(entry) == claim.notes[0],
                  entry.linkedTransactionIDs.isEmpty,
                  try !Self.hasGroup(sourceID: entry.id, in: context),
                  try !Self.hasCandidate(sourceID: entry.id, in: context),
                  try !Self.hasFormalSource(sourceID: entry.id, in: context) else {
                throw TranscriptionError.sourceChanged
            }
            let thread = LinkedNotes.sorted(try Self.entries(claimedWith: claim.token, in: context), first: entry.id)
            guard thread.map({ RawEntrySourceSnapshot($0) }) == claim.notes else { throw TranscriptionError.sourceChanged }
            // Recheck safety and current account references at the persistence
            // boundary; valid but incomplete fields remain nil and pending.
            let accounts = try AccountStore.groups(in: claim.container).map(ParsingAccount.init)
            let safe = try PendingCandidateSafety.validate(parsed, source: claim.source, accounts: accounts)
                .kept(for: claim.notes[0])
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
            LinkedNotes.insertFollowers(thread.dropFirst(), of: entry.id, now: .now, in: context)
            try persist(context)
            summaries.save(safe.summary, for: safe.id)
        } catch {
            context.rollback()
            // A commit may have succeeded even if its acknowledgement was lost.
            // Inspect committed storage before reporting failure or retrying.
            if let committed = try? PendingCandidateReader.load(sourceID: claim.source.id, in: claim.container),
               committed.id == parsed.id, committed.source == claim.notes[0] {
                summaries.save(parsed.summary, for: parsed.id)
                return
            }
            if let known = error as? ParsingError { throw known }
            if let known = error as? TranscriptionError { throw known }
            throw TranscriptionError.persistenceFailed
        }
    }

    private func recordFailure(_ message: String, for claim: Claim) throws {
        try Self.recordFailure(message, for: claim, persist: persist)
    }

    private static func recordFailure(_ message: String, for claim: Claim,
                                      persist: @escaping (ModelContext) throws -> Void) throws {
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
            for entry in try Self.entries(claimedWith: claim.token, in: context) {
                entry.status = .failed
                entry.errorMessage = message
                entry.transcriptionAttemptID = nil
                entry.updatedAt = .now
            }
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

    /// safeMessage(_:) in Chinese, for RawEntry.errorMessage (shown through AppText.display).
    private static func storedMessage(_ error: Error) -> String {
        if error is CancellationError { return ParsingError.cancelled.storedMessage }
        return (error as? ParsingError)?.storedMessage
            ?? (error as? TranscriptionError)?.storedMessage
            ?? ParsingError.requestFailed.storedMessage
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

    private static func entries(claimedWith token: UUID, in context: ModelContext) throws -> [RawEntry] {
        let id: UUID? = token
        return try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.transcriptionAttemptID == id }))
            .filter { $0.status == .processing }
    }

    /// Notes that may still be transcribed, for finding those linked to them.
    private static func openNotes(in container: ModelContainer) -> Set<UUID> {
        let entries = (try? context(in: container).fetch(FetchDescriptor<RawEntry>())) ?? []
        return Set(entries.filter { $0.status == .notTranscribed || $0.status == .failed }.map(\.id))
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
        // 3.0: one entry per account with all its currencies.
        try AccountStore.groups(in: container).map(ParsingAccount.init)
    }
}
