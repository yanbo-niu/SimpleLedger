import CryptoKit
import Foundation
import Observation
import SwiftData

/// The fare entry to open: from a tapped notification or the home card.
struct TransportFareEntry: Identifiable, Equatable {
    let day: Date
    /// What an unsaved reply said, exactly as typed.
    let typed: String
    var id: Date { day }
}

/// 3.10: the evening transport reminder. Owns its settings, keeps the scheduled
/// notifications in step with the saved records, and carries out replies.
@MainActor @Observable
final class TransportReminder {
    static let shared = TransportReminderRuntime.make()

    private(set) var state: TransportReminderState
    private(set) var permission = DailyNotificationPermission.notDetermined
    private(set) var schedulingFailed = false
    /// Days still without a fare, oldest first. The home card asks about the first.
    private(set) var missingDays: [Date] = []
    /// Set by tapping a notification or the home card; the app shows the entry and clears it.
    var entry: TransportFareEntry?

    private let store: TransportReminderStore
    private let center: any TransportReminderCenter
    private let now: () -> Date
    private var isRefreshing = false
    private var needsRefresh = false
    private var wantsPermission = false
    /// Brings up today's card when the reminder time passes while the app is open.
    private var wake: Task<Void, Never>?

    init(store: TransportReminderStore, center: any TransportReminderCenter,
         now: @escaping () -> Date = { LedgerClock.now }) {
        self.store = store
        self.center = center
        self.now = now
        state = store.load()
    }

    private func change(_ edit: (inout TransportReminderState) -> Void) {
        edit(&state)
        store.save(state)
    }

    // MARK: Settings

    func setEnabled(_ enabled: Bool, in container: ModelContainer) async {
        guard enabled != state.isEnabled else { return }
        let groups = TransportFareAccount.eligible((try? AccountStore.groups(in: container)) ?? [])
        let keepsAccount = groups.contains { $0.id == state.accountID }
        let today = TransportFareDays.key(now())
        change {
            $0.isEnabled = enabled
            if enabled {
                $0.startDay = today
                if !keepsAccount { $0.accountID = TransportFareAccount.suggested(groups) }
            } else {
                $0.unsavedReplies = [:]
            }
        }
        wantsPermission = enabled
        await refresh(in: container)
    }

    func setTime(hour: Int, minute: Int, in container: ModelContainer) async {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return }
        change { $0.hour = hour; $0.minute = minute }
        await refresh(in: container)
    }

    func setAccount(_ id: UUID?, in container: ModelContainer) async {
        change { $0.accountID = id }
        await refresh(in: container)
    }

    // MARK: Scheduling

    /// Makes the pending notifications match the records and settings. Calls
    /// that arrive while one is running are merged into one more pass.
    func refresh(in container: ModelContainer) async {
        needsRefresh = true
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        while needsRefresh {
            needsRefresh = false
            permission = await center.authorization()
            if wantsPermission {
                wantsPermission = false
                if permission == .notDetermined {
                    try? await center.requestAuthorization()
                    permission = await center.authorization()
                }
            }
            let pending = await center.pending()
            let delivered = await center.deliveredIDs()
            // From here to the first change no other work runs: one consistent read.
            let time = now()
            let oldest = TransportFareDays.offset(-30, from: LedgerTransaction.transactionCalendar.startOfDay(for: time))
            // Unreadable records: leave what is scheduled instead of guessing.
            guard let recorded = try? TransportFareDays.recorded(from: oldest, in: container) else { continue }
            missingDays = TransportFareDays.missing(state, recorded: recorded, now: time)
            wakeAtReminderTime(from: time, in: container)
            let oldestKey = TransportFareDays.key(oldest)
            let tidy = state.skippedDays.filter { $0 >= oldestKey }
            let unsaved = state.unsavedReplies.filter { $0.key >= oldestKey }
            if tidy != state.skippedDays || unsaved != state.unsavedReplies {
                change { $0.skippedDays = tidy; $0.unsavedReplies = unsaved }
            }
            let wanted = TransportReminderPlan.make(state, recorded: recorded, accountText: accountText(in: container),
                                                    permitted: permission.permitsScheduling, now: time)
            center.removeDelivered(delivered.filter { isOutdated($0, recorded: recorded) }.sorted())
            let wantedIDs = Set(wanted.map(\.id))
            await center.removePending(pending.keys.filter { !wantedIDs.contains($0) }.sorted())
            var failed = false
            for request in wanted where pending[request.id] != .some(request) {
                if needsRefresh { break }
                do { try await center.add(request) } catch { failed = true }
            }
            schedulingFailed = failed
        }
    }

    private func wakeAtReminderTime(from time: Date, in container: ModelContainer) {
        wake?.cancel()
        wake = nil
        let wait = state.fireDate(on: LedgerTransaction.transactionCalendar.startOfDay(for: time)).timeIntervalSince(time)
        guard state.isEnabled, wait > 0 else { return }
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            // Not awaited here: refresh replaces this very task.
            Task { await self?.refresh(in: container) }
        }
    }

    /// A delivered notification with nothing left to answer.
    private func isOutdated(_ id: String, recorded: Set<String>) -> Bool {
        if id.hasPrefix(TransportReminderPlan.prefix) {
            let day = String(id.dropFirst(TransportReminderPlan.prefix.count))
            return !state.isEnabled || recorded.contains(day) || state.skippedDays.contains(day)
        }
        if id.hasPrefix(TransportReminderPlan.followUpPrefix) {
            return state.unsavedReplies[String(id.dropFirst(TransportReminderPlan.followUpPrefix.count))] == nil
        }
        return false
    }

    /// "记到：交通卡（SGD）"; nil while no usable default account is chosen.
    private func accountText(in container: ModelContainer) -> String? {
        guard let (group, line) = try? TransportFareAccount.resolve(state.accountID, in: container) else { return nil }
        return String(localized: "记到：\(group.name)（\(line.currency)）")
    }

    /// While the app is open: a day settled a moment ago is not asked about.
    func shouldPresent(day: String, in container: ModelContainer?) -> Bool {
        guard state.isEnabled, !state.skippedDays.contains(day) else { return false }
        guard let container, let date = TransportFareDays.day(day),
              let recorded = try? TransportFareDays.recorded(from: date, in: container) else { return true }
        return !recorded.contains(day)
    }

    // MARK: Replies

    /// `open` opens the app's one store when the app was not running. The save
    /// is finished, or its failure stored and announced, before this returns.
    func handle(_ reply: TransportReminderReply, open: () throws -> ModelContainer) async {
        guard let day = TransportFareDays.day(reply.day) else { return }
        switch reply.action {
        case .open:
            openEntry(for: day)
        case .skip:
            change { $0.skippedDays.insert(reply.day); $0.unsavedReplies[reply.day] = nil }
        case .amount(let text):
            guard !state.handledReplies.contains(reply.id) else { return }
            // Stored first: whatever happens next, what was typed is not lost.
            change { $0.unsavedReplies[reply.day] = text }
            var failure: Error?
            do {
                try TransportFareSaver.save(id: Self.recordID(for: reply), day: day, text: text,
                                            accountID: state.accountID, in: open())
                change {
                    $0.unsavedReplies[reply.day] = nil
                    $0.skippedDays.remove(reply.day)
                }
            } catch {
                failure = error
            }
            change {
                $0.handledReplies.append(reply.id)
                $0.handledReplies = Array($0.handledReplies.suffix(60))
            }
            if let failure { await announce(failure, day: day, text: text) }
        }
    }

    // MARK: Entry sheet

    func openEntry(for day: Date) {
        entry = TransportFareEntry(day: day, typed: state.unsavedReplies[TransportFareDays.key(day)] ?? "")
    }

    /// What the entry sheet starts with: the default account when it can be
    /// used, and the typed amount when it can be read.
    func prefill(for entry: TransportFareEntry, in container: ModelContainer) -> (accountID: UUID?, amountText: String) {
        let account = try? TransportFareAccount.resolve(state.accountID, in: container)
        let currency = account?.line.currency ?? ManualTransactionDraft().currency
        let cents = try? TransportFareAmount.cents(from: entry.typed, currency: currency)
        return (account?.group.id, cents.map { Money.formatted($0, currency: currency) } ?? "")
    }

    /// `savedDay` differs from the entry's day when the user changed the date.
    func entrySaved(_ entry: TransportFareEntry, savedDay: Date) {
        change {
            $0.unsavedReplies[TransportFareDays.key(entry.day)] = nil
            $0.skippedDays.remove(TransportFareDays.key(savedDay))
        }
    }

    /// 没坐车, chosen inside the app.
    func skip(_ day: Date, in container: ModelContainer) async {
        let key = TransportFareDays.key(day)
        change { $0.skippedDays.insert(key); $0.unsavedReplies[key] = nil }
        await refresh(in: container)
    }

    private func announce(_ error: Error, day: Date, text: String) async {
        let date = AppDateFormat.string(day, "M月d日")
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let reason = error.localizedDescription
        try? await center.postFollowUp(day: TransportFareDays.key(day),
            title: String(localized: "\(date)的交通费没有保存"),
            body: typed.isEmpty ? reason : String(localized: "填写的内容：\(typed)。\(reason)"))
    }

    /// The same reply always makes the same record ID.
    static func recordID(for reply: TransportReminderReply) -> UUID {
        let b = Array(SHA256.hash(data: Data(reply.id.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
