import Foundation
import Testing
import UserNotifications
@testable import SimpleLedger

@MainActor
struct DailyNotificationSchedulerTests {
    private struct Failure: Error {}

    private final class Clock {
        var value: Date
        init(_ value: Date) { self.value = value }
    }

    private final class MemoryStore: DailyNotificationStateStore {
        var state = DailyNotificationState()
        var failLoad = false
        var failSave = false
        var saves = 0
        func load() throws -> DailyNotificationState {
            if failLoad { throw Failure() }
            return state
        }
        func save(_ state: DailyNotificationState) throws {
            if failSave { throw Failure() }
            self.state = state
            saves += 1
        }
    }

    /// This double never calls UNUserNotificationCenter or the user's settings.
    private final class Center: DailyNotificationCenter {
        var permission = DailyNotificationPermission.allowed
        var permissionAfterRequest = DailyNotificationPermission.allowed
        var permissionRequests = 0
        var pendingValues: [String: DailyNotificationPending] = [:]
        var delivered: Set<String> = []
        var added: [DailyNotificationReservation] = []
        var removed: [String] = []
        var failAfterAdding = false
        var failPermissionRequest = false
        var onAdd: ((DailyNotificationReservation) async -> Void)?
        var onPending: (() async -> Void)?
        var onRemove: (() async -> Void)?
        var onAuthorization: (() async -> Void)?

        func authorization() async -> DailyNotificationPermission {
            await onAuthorization?()
            return permission
        }
        func requestAuthorization() async throws {
            permissionRequests += 1
            if failPermissionRequest { throw Failure() }
            permission = permissionAfterRequest
        }
        func pending() async -> [DailyNotificationPending] {
            await onPending?()
            return Array(pendingValues.values)
        }
        func deliveredIDs() async -> Set<String> { delivered }
        func remove(ids: [String]) async {
            removed += ids
            for id in ids { pendingValues.removeValue(forKey: id) }
            await onRemove?()
        }
        func add(_ reservation: DailyNotificationReservation, content: DailyNotificationContent) async throws {
            added.append(reservation)
            pendingValues[reservation.id] = DailyNotificationPending(id: reservation.id,
                fireDate: reservation.fireDate, isCurrentGenericRequest: true)
            await onAdd?(reservation)
            if failAfterAdding { throw Failure() }
        }
    }

    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var beforeEight: Date { date("2026-11-04T07:00:00+08:00") }
    private var todayID: String { "simpleledger.daily.2026-11-04" }
    private func enabled(hour: Int = 8, minute: Int = 0) -> DailyNotificationSettings {
        DailyNotificationSettings(isEnabled: true, hour: hour, minute: minute)
    }
    private func scheduler(store: MemoryStore, center: Center, clock: Clock) -> DailyNotificationScheduler {
        DailyNotificationScheduler(store: store, center: center, now: { clock.value })
    }

    @Test func defaultDisabledDoesNotAskPermissionOrSchedule() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.permission = .notDetermined
        let value = scheduler(store: store, center: center, clock: clock)
        await value.refresh()
        #expect(!value.settings.isEnabled)
        #expect(value.settings.hour == 8 && value.settings.minute == 0)
        #expect(center.permissionRequests == 0)
        #expect(center.added.isEmpty)
        #expect(value.scheduledCount == 0 && value.scheduledThrough == nil)
    }

    @Test func explicitEnableRequestsPermissionOnceAndSchedulesExactFutureTimes() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.permission = .notDetermined
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        #expect(center.permissionRequests == 1)
        #expect(center.added.count == 60)
        #expect(center.added.first?.fireDate == date("2026-11-04T08:00:00+08:00"))
        #expect(Set(center.added.map(\.id)).count == 60)
        #expect(center.added.allSatisfy { $0.fireDate > beforeEight })
        #expect(value.scheduledCount == 60)
        #expect(value.scheduledThrough == date("2027-01-02T08:00:00+08:00"))
        #expect(value.message == nil)
    }

    @Test func restoringEnabledSettingNeverRequestsPermissionOnItsOwn() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        store.state.settings = enabled()
        center.permission = .notDetermined
        let value = scheduler(store: store, center: center, clock: clock)
        await value.refresh()
        #expect(center.permissionRequests == 0)
        #expect(center.added.isEmpty)
        #expect(value.permission == .notDetermined)
        #expect(value.settings.isEnabled)
    }

    @Test func deniedPermissionKeepsOptInButDoesNotScheduleOrAskAgain() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.permission = .notDetermined
        center.permissionAfterRequest = .denied
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        await value.refresh()
        await value.update(enabled())
        #expect(center.permissionRequests == 1)
        #expect(value.permission == .denied)
        #expect(value.settings.isEnabled)
        #expect(center.added.isEmpty && value.scheduledCount == 0)
    }

    @Test func revokedPermissionCancelsPendingAndRegrantDoesNotReplayToday() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        center.permission = .denied
        await value.refresh()
        #expect(center.pendingValues.isEmpty)
        #expect(value.scheduledCount == 0)
        center.permission = .allowed
        await value.refresh()
        #expect(center.pendingValues.count == 60)
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.permissionRequests == 0)
    }

    @Test func quietPermissionSchedulesButDisabledSystemAlertsDoNot() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        center.permission = .quiet
        await value.update(enabled())
        #expect(value.permission == .quiet && value.scheduledCount == 60)
        center.permission = .alertsDisabled
        await value.refresh()
        #expect(center.pendingValues.isEmpty && value.scheduledCount == 0)
        #expect(center.permissionRequests == 0)
    }

    @Test func repeatedRefreshKeepsSameRequestsWithoutReplacingOrDuplicating() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        let original = center.pendingValues
        for _ in 0..<3 { await value.refresh() }
        #expect(center.added.count == 60)
        #expect(center.removed.isEmpty)
        #expect(center.pendingValues == original)
        #expect(!value.isBusy)
    }

    @Test func restartWithMatchingPendingPreservesTodayAndDoesNotAddAgain() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        let reopened = scheduler(store: store, center: center, clock: clock)
        await reopened.refresh()
        #expect(center.added.count == 60)
        #expect(center.pendingValues[todayID]?.fireDate == date("2026-11-04T08:00:00+08:00"))
        #expect(reopened.scheduledCount == 60)
    }

    @Test func reopeningAfterSixtyOneDaysRenewsFutureOnlyWithoutReplayingExpiredReminders() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        let originalIDs = Set(center.added.map(\.id))
        #expect(center.added.count == 60)

        // The app has had no execution opportunity for 61 days. All original
        // one-shot requests have expired, and delivery history may be cleared.
        clock.value = date("2027-01-04T09:00:00+08:00")
        center.pendingValues = center.pendingValues.filter { _, request in
            (request.fireDate ?? .distantPast) > clock.value
        }
        center.delivered.removeAll()
        #expect(center.pendingValues.isEmpty)
        let reopened = scheduler(store: store, center: center, clock: clock)
        await reopened.refresh()

        let renewed = Array(center.added.dropFirst(60))
        #expect(renewed.count == 60)
        #expect(originalIDs.isDisjoint(with: renewed.map(\.id)))
        #expect(renewed.first?.fireDate == date("2027-01-05T08:00:00+08:00"))
        #expect(renewed.last?.fireDate == date("2027-03-05T08:00:00+08:00"))
        #expect(renewed.allSatisfy { $0.fireDate > clock.value })
        #expect(store.state.blockedThrough == date("2027-01-03T00:00:00+08:00"))
        #expect(Set(store.state.reservations.map(\.id)) == Set(renewed.map(\.id)))
        #expect(reopened.scheduledCount == 60 && reopened.scheduledThrough == renewed.last?.fireDate)
        #expect(reopened.message == nil)

        await scheduler(store: store, center: center, clock: clock).refresh()
        #expect(center.added.count == 120)
        #expect(center.pendingValues.count == 60)
    }

    @Test func restartWithoutPendingTreatsTodayAsUncertainEvenWithoutDeliveredHistory() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        center.pendingValues.removeAll()
        center.delivered.removeAll()
        let reopened = scheduler(store: store, center: center, clock: clock)
        await reopened.refresh()
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.pendingValues.count == 60)
        #expect(store.state.blockedThrough == date("2026-11-04T00:00:00+08:00"))
    }

    @Test func changingTimeCancelsOldTimesAndStartsTomorrowForReservedToday() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        await value.update(enabled(hour: 9, minute: 35))
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.pendingValues.count == 60)
        #expect(center.pendingValues["simpleledger.daily.2026-11-05"]?.fireDate == date("2026-11-05T09:35:00+08:00"))
        #expect(center.pendingValues.values.allSatisfy {
            guard let fire = $0.fireDate else { return false }
            let parts = LedgerTransaction.transactionCalendar.dateComponents([.hour, .minute], from: fire)
            return parts.hour == 9 && parts.minute == 35
        })
        #expect(value.settings == enabled(hour: 9, minute: 35))
    }

    @Test func disablingAndReenablingCancelsAllButNeverResurrectsCurrentDay() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        await value.update(DailyNotificationSettings())
        #expect(center.pendingValues.isEmpty)
        #expect(!store.state.settings.isEnabled)
        #expect(value.scheduledThrough == nil)
        await value.update(enabled())
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.pendingValues.count == 60)
    }

    @Test func everyAddHasAlreadyPersistedItsReservation() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.onAdd = { reservation in
            #expect(store.saves > 0)
            #expect(store.state.settings.isEnabled)
            #expect(store.state.reservations.contains(reservation))
        }
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        #expect(center.added.count == 60)
    }

    @Test func failedSaveAddsNothingAndCancelsStaleOwnRequests() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        let before = store.state
        let addCount = center.added.count
        store.failSave = true
        await value.update(enabled(hour: 10))
        #expect(center.added.count == addCount)
        #expect(center.pendingValues.isEmpty)
        #expect(store.state == before)
        #expect(value.message != nil && value.scheduledCount == 0)
    }

    @Test func unreadableStateFailsClosedWithoutOverwritingEvidence() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        let original = store.state, saveCount = store.saves, addCount = center.added.count
        store.failLoad = true
        await value.refresh()
        #expect(store.state == original && store.saves == saveCount)
        #expect(center.added.count == addCount)
        #expect(center.pendingValues.isEmpty)
        #expect(value.message != nil && !value.isBusy)
    }

    @Test func addSucceededButResponseLostDoesNotRepeatTodayAfterRetryOrRestart() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.failAfterAdding = true
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        #expect(center.added.count == 1)
        #expect(center.added.first?.id == todayID)
        #expect(store.state.reservations.contains { $0.id == todayID })
        #expect(center.pendingValues.isEmpty)
        #expect(value.message != nil)
        center.failAfterAdding = false
        await scheduler(store: store, center: center, clock: clock).refresh()
        #expect(center.added.filter { $0.id == todayID }.count == 1)
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.pendingValues.count == 60)
    }

    @Test func disableArrivingDuringAddRemovesInFlightOldSchedule() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        center.onAdd = { _ in
            center.onAdd = nil
            await value.update(DailyNotificationSettings())
        }
        await value.update(enabled())
        #expect(center.added.count == 1)
        #expect(center.pendingValues.isEmpty)
        #expect(!value.settings.isEnabled && !store.state.settings.isEnabled)
        #expect(value.scheduledCount == 0 && !value.isBusy)
    }

    @Test func timeChangeArrivingDuringAddLeavesOnlyLatestTime() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        center.onAdd = { _ in
            center.onAdd = nil
            await value.update(enabled(hour: 11, minute: 20))
        }
        await value.update(enabled())
        #expect(value.settings == enabled(hour: 11, minute: 20))
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.pendingValues.count == 60)
        #expect(center.pendingValues.values.allSatisfy {
            guard let fire = $0.fireDate else { return false }
            return LedgerTransaction.transactionCalendar.component(.hour, from: fire) == 11
                && LedgerTransaction.transactionCalendar.component(.minute, from: fire) == 20
        })
    }

    @Test func reentrantForegroundRefreshDoesNotCreateASecondBatch() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        let value = scheduler(store: store, center: center, clock: clock)
        center.onAdd = { _ in
            center.onAdd = nil
            await value.refresh()
        }
        await value.update(enabled())
        #expect(center.added.count == 60)
        #expect(center.pendingValues.count == 60)
        #expect(value.message == nil && !value.isBusy)
    }

    @Test func permissionQueryCrossingConfiguredTimeNeverBackfillsToday() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.onAuthorization = { clock.value = date("2026-11-04T08:00:00+08:00") }
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.added.first?.fireDate == date("2026-11-05T08:00:00+08:00"))
        #expect(center.added.allSatisfy { $0.fireDate > clock.value })
    }

    @Test func clockCrossingMidnightDuringPendingReadUsesNewSingaporeDay() async {
        let store = MemoryStore(), center = Center()
        let clock = Clock(date("2026-12-31T23:59:59+08:00"))
        center.onPending = { clock.value = date("2027-01-01T00:00:00+08:00") }
        await scheduler(store: store, center: center, clock: clock).update(enabled(hour: 0))
        #expect(center.added.first?.fireDate == date("2027-01-02T00:00:00+08:00"))
        #expect(center.pendingValues["simpleledger.daily.2027-01-01"] == nil)
    }

    @Test func timePassingAfterClaimsAreSavedSkipsExpiredRequestBeforeAdd() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.onRemove = { clock.value = date("2026-11-04T08:00:01+08:00") }
        await scheduler(store: store, center: center, clock: clock).update(enabled())
        #expect(center.pendingValues[todayID] == nil)
        #expect(center.added.count == 59)
        #expect(center.added.allSatisfy { $0.fireDate > clock.value })
        #expect(store.state.reservations.contains { $0.id == todayID })
    }

    @Test func failureCancelsOnlyDailyNamespaceAndRetainsUnrelatedNotification() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.pendingValues["unrelated.reminder"] = DailyNotificationPending(id: "unrelated.reminder",
            fireDate: date("2026-11-05T12:00:00+08:00"), isCurrentGenericRequest: false)
        store.failSave = true
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        #expect(center.pendingValues["unrelated.reminder"] != nil)
        #expect(!center.removed.contains("unrelated.reminder"))
        #expect(center.added.isEmpty)
    }

    @Test func permissionRequestFailureDoesNotSaveAnEnabledScheduleOrAddRequests() async {
        let store = MemoryStore(), center = Center(), clock = Clock(beforeEight)
        center.permission = .notDetermined
        center.failPermissionRequest = true
        let value = scheduler(store: store, center: center, clock: clock)
        await value.update(enabled())
        #expect(center.permissionRequests == 1)
        #expect(center.added.isEmpty)
        #expect(!store.state.settings.isEnabled)
        #expect(value.message != nil && !value.isBusy)
    }

    @Test func fileStorePersistsPreferencesClaimsAndFenceAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notifications/state.json")
        let first = FileDailyNotificationStateStore(url: url)
        #expect(try first.load() == DailyNotificationState())
        var state = DailyNotificationState()
        state.settings = enabled(hour: 23, minute: 59)
        state.blockedThrough = date("2026-11-04T00:00:00+08:00")
        state.reservations = [DailyNotificationReservation(id: "simpleledger.daily.2026-11-05",
            fireDate: date("2026-11-05T23:59:00+08:00"))]
        try first.save(state)
        #expect(try FileDailyNotificationStateStore(url: url).load() == state)
        state.settings.isEnabled = false
        try first.save(state)
        #expect(try FileDailyNotificationStateStore(url: url).load() == state)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("actualAmount") && !text.contains("originalText") && !text.contains("apiKey"))
    }

    @Test func malformedFileIsRejectedWithoutOverwritingOrResettingIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let broken = Data("{\"version\":1,\"settings\":".utf8)
        try broken.write(to: url)
        #expect(throws: (any Error).self) { try FileDailyNotificationStateStore(url: url).load() }
        #expect(try Data(contentsOf: url) == broken)
    }

    @Test func fileStoreRejectsFutureVersionDuplicateClaimsAndMismatchedDayIdentity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let reservation = DailyNotificationReservation(id: todayID, fireDate: date("2026-11-04T08:00:00+08:00"))
        var future = DailyNotificationState()
        future.version = 2
        var duplicate = DailyNotificationState()
        duplicate.reservations = [reservation, reservation]
        var mismatch = DailyNotificationState()
        mismatch.reservations = [DailyNotificationReservation(id: todayID,
            fireDate: date("2026-11-05T08:00:00+08:00"))]
        var invalidTime = DailyNotificationState()
        invalidTime.settings.hour = 24
        for state in [future, duplicate, mismatch, invalidTime] {
            let bytes = try JSONEncoder().encode(state)
            try bytes.write(to: url, options: .atomic)
            #expect(throws: (any Error).self) { try FileDailyNotificationStateStore(url: url).load() }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test func fileStoreRejectsFiniteExtremeReservationAndFenceDatesWithoutCalendarDecoding() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        for seconds in [Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude] {
            let extreme = Date(timeIntervalSinceReferenceDate: seconds)
            var reservationState = DailyNotificationState()
            reservationState.reservations = [DailyNotificationReservation(id: todayID, fireDate: extreme)]
            var fenceState = DailyNotificationState()
            fenceState.blockedThrough = extreme
            for state in [reservationState, fenceState] {
                let bytes = try JSONEncoder().encode(state)
                try bytes.write(to: url, options: .atomic)
                #expect(throws: DailyNotificationError.self) { try FileDailyNotificationStateStore(url: url).load() }
                #expect(try Data(contentsOf: url) == bytes)
            }
        }
    }

    @Test func fileStoreRejectsFenceThatIsNotSingaporeMidnight() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        for fence in [date("2026-11-04T00:00:01+08:00"), date("2026-11-04T00:00:00Z")] {
            var state = DailyNotificationState()
            state.blockedThrough = fence
            let bytes = try JSONEncoder().encode(state)
            try bytes.write(to: url, options: .atomic)
            #expect(throws: DailyNotificationError.self) { try FileDailyNotificationStateStore(url: url).load() }
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test func fileStoreRejectsTwoDifferentTimesClaimingTheSameSingaporeDay() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        var state = DailyNotificationState()
        state.settings = enabled()
        state.reservations = [
            DailyNotificationReservation(id: todayID, fireDate: date("2026-11-04T08:00:00+08:00")),
            DailyNotificationReservation(id: todayID, fireDate: date("2026-11-04T09:00:00+08:00"))
        ]
        let bytes = try JSONEncoder().encode(state)
        try bytes.write(to: url, options: .atomic)
        #expect(throws: DailyNotificationError.self) { try FileDailyNotificationStateStore(url: url).load() }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func plannerRejectsFiniteExtremeCurrentDatesBeforeUsingCalendar() {
        for seconds in [Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude] {
            #expect(throws: DailyNotificationError.self) {
                try DailyNotificationPlan.make(state: DailyNotificationState(), settings: enabled(),
                    permitted: true, pending: [], deliveredIDs: [],
                    now: Date(timeIntervalSinceReferenceDate: seconds))
            }
        }
    }

    @Test func nativeRequestUsesCompleteSingaporeDateAndGenericContentOnly() throws {
        let reservation = DailyNotificationReservation(id: "simpleledger.daily.2027-01-01",
            fireDate: date("2027-01-01T08:00:00+08:00"))
        let request = NativeDailyNotificationCenter.request(reservation)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let components = trigger.dateComponents
        #expect(!trigger.repeats)
        #expect(components.calendar?.identifier == .gregorian)
        #expect(components.timeZone?.identifier == "Asia/Singapore")
        #expect(components.year == 2027 && components.month == 1 && components.day == 1)
        #expect(components.hour == 8 && components.minute == 0 && components.second == 0)
        #expect(request.identifier == reservation.id)
        #expect(request.content.title == "昨天的账")
        #expect(request.content.body == DailyNotificationPlan.body)
        #expect(request.content.userInfo.count == 1)
        #expect(request.content.userInfo["dailyFormat"] as? Int == 2)
        let built = NativeDailyNotificationCenter.request(reservation, content: DailyNotificationContent(
            title: "昨天的账", body: "昨天记了 1 笔收支，净支出 S$5.80。点开看看明细吧。"))
        #expect(built.content.body == "昨天记了 1 笔收支，净支出 S$5.80。点开看看明细吧。")
        #expect(request.content.sound != nil)
    }
}
