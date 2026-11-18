import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class DailyNotificationRoute {
    static let shared = DailyNotificationRoute()
    var showsReport = false
}

enum DailyNotificationRuntime {
    static func makeScheduler() -> DailyNotificationScheduler {
        #if DEBUG
        if let isolated = Stage28NotificationTestSupport.scheduler() { return isolated }
        #endif
        let url = URL.applicationSupportDirectory.appendingPathComponent("DailyNotifications/state.json")
        return DailyNotificationScheduler(store: FileDailyNotificationStateStore(url: url),
                                          center: NativeDailyNotificationCenter())
    }
}
