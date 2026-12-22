import Foundation
import Observation

@MainActor
protocol DailyNotificationStateStore {
    func load() throws -> DailyNotificationState
    func save(_ state: DailyNotificationState) throws
}

/// A separate atomic file contains only notification preferences and day claims.
/// No financial data, API keys or SwiftData schema changes are involved.
final class FileDailyNotificationStateStore: DailyNotificationStateStore {
    let url: URL
    init(url: URL) { self.url = url }
    func load() throws -> DailyNotificationState {
        guard FileManager.default.fileExists(atPath: url.path) else { return DailyNotificationState() }
        let state = try JSONDecoder().decode(DailyNotificationState.self, from: Data(contentsOf: url))
        guard state.isValid else { throw DailyNotificationError.invalidState }
        return state
    }
    func save(_ state: DailyNotificationState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum DailyNotificationPermission: Equatable {
    case notDetermined, denied, allowed, quiet, alertsDisabled
    var permitsScheduling: Bool { self == .allowed || self == .quiet }
    var label: String {
        switch self {
        case .notDetermined: String(localized: "尚未授权")
        case .denied: String(localized: "未授权")
        case .allowed: String(localized: "已允许")
        case .quiet: String(localized: "静默通知（由系统决定是否显示）")
        case .alertsDisabled: String(localized: "系统提醒已关闭")
        }
    }
}

@MainActor
protocol DailyNotificationCenter {
    func authorization() async -> DailyNotificationPermission
    func requestAuthorization() async throws
    func pending() async -> [DailyNotificationPending]
    func deliveredIDs() async -> Set<String>
    func remove(ids: [String]) async
    func add(_ reservation: DailyNotificationReservation, content: DailyNotificationContent) async throws
}

@MainActor @Observable
final class DailyNotificationScheduler {
    private(set) var settings = DailyNotificationSettings()
    private(set) var permission = DailyNotificationPermission.notDetermined
    private(set) var isBusy = false
    private(set) var message: String?
    private(set) var scheduledThrough: Date?
    private(set) var scheduledCount = 0
    private let store: any DailyNotificationStateStore
    private let center: any DailyNotificationCenter
    private let now: () -> Date
    private var queuedSettings: DailyNotificationSettings?
    private var wantsPermission = false
    private var needsRefresh = false
    /// Builds the text for the day before each fire date, in order. Set by the app
    /// once the model container exists; every refresh rebuilds all pending texts
    /// (3.5: together, before any system await, so the records are read once).
    var contentProvider: @MainActor ([Date]) -> [DailyNotificationContent] = { $0.map { _ in .generic } }

    init(store: any DailyNotificationStateStore, center: any DailyNotificationCenter,
         now: @escaping () -> Date = { LedgerClock.now }) {
        self.store = store
        self.center = center
        self.now = now
        do { settings = try store.load().settings }
        catch { message = DailyNotificationError.persistence.localizedDescription }
    }

    /// Calls that arrive during a system await are coalesced, then reconciled in
    /// order. Disabling/time changes invalidate the old add loop immediately.
    func update(_ settings: DailyNotificationSettings) async {
        queuedSettings = settings
        wantsPermission = settings.isEnabled
        await refresh()
    }

    func refresh() async {
        needsRefresh = true
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        while needsRefresh {
            needsRefresh = false
            let requested = queuedSettings
            queuedSettings = nil
            let requestPermission = wantsPermission
            wantsPermission = false
            do {
                let original: DailyNotificationState
                do { original = try store.load() }
                catch { throw DailyNotificationError.persistence }
                let desired = requested ?? original.settings
                permission = await center.authorization()
                if requestPermission && desired.isEnabled && permission == .notDetermined {
                    try await center.requestAuthorization()
                    permission = await center.authorization()
                }
                let pending = await center.pending()
                let delivered = await center.deliveredIDs()
                let plan = try DailyNotificationPlan.make(state: original, settings: desired,
                    permitted: permission.permitsScheduling, pending: pending, deliveredIDs: delivered, now: now())
                // Commit claims before any add. A lost completion cannot lead to
                // recreating today's possibly delivered request after restart.
                do { try store.save(plan.state) }
                catch { throw DailyNotificationError.persistence }
                settings = desired
                await center.remove(ids: plan.removeIDs)
                let texts = plan.requests.isEmpty ? [] : contentProvider(plan.requests.map(\.fireDate))
                for (reservation, content) in zip(plan.requests, texts) {
                    if queuedSettings != nil { break }
                    guard reservation.fireDate > now() else { continue }
                    if pending.contains(where: { $0.id == reservation.id && $0.fireDate == reservation.fireDate
                        && $0.isCurrentGenericRequest && ($0.content == nil || $0.content == content) }) { continue }
                    try await center.add(reservation, content: content)
                }
                let actual = await center.pending()
                let future = actual.filter { $0.isCurrentGenericRequest && ($0.fireDate ?? .distantPast) > now() }
                scheduledCount = future.count
                scheduledThrough = future.compactMap(\.fireDate).max()
                message = nil
            } catch {
                message = (error as? DailyNotificationError ?? .scheduling).localizedDescription
                // Failure is fail-closed: no stale time configuration is retained.
                let own = await center.pending().filter { $0.id.hasPrefix(DailyNotificationPlan.prefix) }
                await center.remove(ids: own.map(\.id))
                scheduledCount = 0
                scheduledThrough = nil
            }
        }
    }
}
