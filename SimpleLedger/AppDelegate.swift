import Foundation
import UIKit
import UserNotifications

/// App-level system callbacks: daily-notification taps and banners, and the
/// background URLSession wake-up that delivers transcription results (2.7).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        DemoTapIndicator.installIfNeeded()
        #endif
        return true
    }

    /// 2.7: the system woke the app to deliver transcription results.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundTranscriptionSession.shared.identifier else { return completionHandler() }
        // UIKit calls this handler on the main thread; the session invokes it there too.
        nonisolated(unsafe) let finish = completionHandler
        BackgroundTranscriptionSession.shared.handleEvents { finish() }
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
