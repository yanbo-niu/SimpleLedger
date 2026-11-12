#if DEBUG
import Foundation
import SwiftData

/// Test-only notification center; all ordinary UI/unit hosts avoid real system
/// scheduling and production preferences. A UUID is required for persistence.
enum Stage28NotificationTestSupport {
    static var testID: UUID? {
        guard ProcessInfo.processInfo.arguments.contains("-stage28-notification-test"),
              let raw = ProcessInfo.processInfo.environment["STAGE28_NOTIFICATION_ID"] else { return nil }
        return UUID(uuidString: raw)
    }
    static var opensReport: Bool {
        testID != nil && ProcessInfo.processInfo.arguments.contains("-stage28-open-report")
    }
    static func scheduler() -> DailyNotificationScheduler? {
        let arguments = ProcessInfo.processInfo.arguments
        guard testID != nil || Stage15TestIsolation.isUnitTestHost || arguments.contains(where: { $0.hasPrefix("-stage") }) else {
            return nil
        }
        let url = URL.applicationSupportDirectory.appendingPathComponent("Stage28NotificationTests")
            .appendingPathComponent((testID ?? UUID()).uuidString).appendingPathComponent("state.json")
        let permission: DailyNotificationPermission
        switch ProcessInfo.processInfo.environment["STAGE28_PERMISSION"] {
        case "denied": permission = .denied
        case "allowed": permission = .allowed
        default: permission = .notDetermined
        }
        let center: any DailyNotificationCenter
        if testID != nil && ProcessInfo.processInfo.environment["STAGE28_NATIVE_CENTER"] == "1" {
            center = NativeDailyNotificationCenter()
        } else { center = TestDailyNotificationCenter(permission: permission) }
        return DailyNotificationScheduler(store: FileDailyNotificationStateStore(url: url), center: center)
    }
    static func seed(in container: ModelContainer) throws {
        guard testID != nil, ProcessInfo.processInfo.arguments.contains("-stage14-account-test"),
              let raw = ProcessInfo.processInfo.environment["STAGE14_STORE_ID"], UUID(uuidString: raw) != nil,
              let fixture = ProcessInfo.processInfo.environment["STAGE28_REPORT_FIXTURE"] else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0,
              try context.fetchCount(FetchDescriptor<RawEntry>()) == 0 else { return }
        let yesterday = FinancialSummaryCalendar.previousDay(relativeTo: .now).start
        if fixture == "unfinished" {
            context.insert(RawEntry(originalText: "昨日待处理记录", createdAt: yesterday))
        } else if fixture == "complete" {
            for cents: Int64 in [580, 200] {
                let record = LedgerTransaction(transactionDate: yesterday, type: .personalExpense,
                    category: .meal, transactionDescription: "昨日测试支出", amountCents: cents,
                    originalInput: "隔离测试")
                try record.setFinancials(.init(actualAmountCents: -cents, movements: [],
                    paymentMethod: cents == 580 ? .rmb : nil), state: .approved)
                context.insert(record)
            }
        }
        try context.save()
    }
}

final class TestDailyNotificationCenter: DailyNotificationCenter {
    var permission: DailyNotificationPermission
    var requests: [String: DailyNotificationReservation] = [:]
    init(permission: DailyNotificationPermission) { self.permission = permission }
    func authorization() async -> DailyNotificationPermission { permission }
    func requestAuthorization() async throws { permission = .allowed }
    func pending() async -> [DailyNotificationPending] {
        requests.values.map { .init(id: $0.id, fireDate: $0.fireDate, isCurrentGenericRequest: true) }
    }
    func deliveredIDs() async -> Set<String> { [] }
    func remove(ids: [String]) async { for id in ids { requests[id] = nil } }
    func add(_ reservation: DailyNotificationReservation, content: DailyNotificationContent) async throws {
        requests[reservation.id] = reservation
    }
}
#endif
