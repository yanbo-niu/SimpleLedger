import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class DailyNotificationRoute {
    static let shared = DailyNotificationRoute()
    var showsReport = false
}

final class DailyNotificationAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// 2.7: the system woke the app to deliver transcription results.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundTranscriptionSession.shared.identifier else { return completionHandler() }
        BackgroundTranscriptionSession.shared.handleEvents(completion: completionHandler)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let isDaily = response.notification.request.identifier.hasPrefix("simpleledger.daily.")
        let opensApp = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if isDaily && opensApp { DailyNotificationRoute.shared.showsReport = true }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Present this one scheduled generic reminder, never create another one.
        completionHandler(notification.request.identifier.hasPrefix("simpleledger.daily.") ? [.banner, .sound] : [])
    }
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
