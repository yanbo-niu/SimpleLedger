#if DEBUG
import Foundation
import SwiftData

/// Test launches never schedule real notifications and never touch the user's
/// transport reminder settings. "STAGE28_PERMISSION" sets the permission.
enum Stage310TransportTestSupport {
    static func reminder() -> TransportReminder? {
        guard Stage15TestIsolation.isTestLaunch else { return nil }
        let center = TestTransportReminderCenter()
        switch ProcessInfo.processInfo.environment["STAGE28_PERMISSION"] {
        case "denied": center.permission = .denied
        case "allowed": center.permission = .allowed
        default: center.permission = .notDetermined
        }
        let store = TransportReminderStore()
        if let days = daysOn {
            var state = TransportReminderState()
            state.isEnabled = true
            // Today's own card would depend on the time of day.
            state.hour = 23
            state.minute = 59
            state.accountID = accountID
            state.startDay = TransportFareDays.key(TransportFareDays.offset(-days, from: LedgerClock.today))
            store.save(state)
        }
        return TransportReminder(store: store, center: center)
    }

    private static let accountID = UUID(uuidString: "31000000-0000-0000-0000-000000000001")!

    /// "STAGE310_DAYS_ON": the reminder was turned on that many days ago, with
    /// one transport card holding SGD 10.00.
    private static var daysOn: Int? {
        guard Stage15TestIsolation.isTestLaunch else { return nil }
        return ProcessInfo.processInfo.environment["STAGE310_DAYS_ON"].flatMap(Int.init)
    }

    /// Only into the isolated UI-test store.
    static func seed(in container: ModelContainer) throws {
        guard daysOn != nil, ProcessInfo.processInfo.arguments.contains("-stage14-account-test") else { return }
        let context = ModelContext(container)
        guard try context.fetchCount(FetchDescriptor<SGDAccount>()) == 0 else { return }
        context.insert(SGDAccount(id: accountID, name: "EZLink", type: .transportCard,
                                  initialBalanceCents: 1_000, currencyCode: "SGD"))
        try context.save()
    }
}

final class TestTransportReminderCenter: TransportReminderCenter {
    var permission = DailyNotificationPermission.allowed
    var requests: [String: TransportReminderRequest] = [:]
    var delivered: Set<String> = []
    var followUps: [(day: String, title: String, body: String)] = []
    var permissionRequests = 0
    var additions = 0

    func authorization() async -> DailyNotificationPermission { permission }
    func requestAuthorization() async throws {
        permissionRequests += 1
        permission = .allowed
    }
    func pending() async -> [String: TransportReminderRequest?] { requests.mapValues { $0 } }
    func deliveredIDs() async -> Set<String> { delivered }
    func removePending(_ ids: [String]) async { for id in ids { requests[id] = nil } }
    func removeDelivered(_ ids: [String]) { delivered.subtract(ids) }
    func add(_ request: TransportReminderRequest) async throws {
        additions += 1
        requests[request.id] = request
    }
    func postFollowUp(day: String, title: String, body: String) async throws {
        followUps.append((day, title, body))
        delivered.insert(TransportReminderPlan.followUpPrefix + day)
    }
}
#endif
