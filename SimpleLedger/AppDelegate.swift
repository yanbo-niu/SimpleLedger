import Foundation
import UIKit
import UserNotifications

/// App-level system callbacks: daily-notification taps and banners, and the
/// background URLSession wake-up that delivers transcription results (2.7).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // 3.10: registered at every launch, before a reply can be delivered.
        NativeTransportReminderCenter.registerCategory()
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
        let isTranscription = response.notification.request.identifier == TranscriptionCompletionNotifier.identifier
        let transport = TransportReminderReply(response)
        Task { @MainActor in
            // 3.10: the fare is saved before iOS is told the reply is done.
            if let transport { await TransportReminderRuntime.respond(to: transport) }
            if isDaily && opensApp { DailyNotificationRoute.shared.showsReport = true }
            // 经典版 stays where it was, as before.
            if isTranscription && opensApp && InterfaceSettings.shared.style == .beta {
                DailyNotificationRoute.shared.opensChat = true
            }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if let day = TransportReminderReply.day(of: notification.request) {
            let isFollowUp = notification.request.identifier.hasPrefix(TransportReminderPlan.followUpPrefix)
            Task { @MainActor in
                let shows = isFollowUp || TransportReminder.shared.shouldPresent(day: day,
                    in: TransportReminderRuntime.openContainer)
                completionHandler(shows ? [.banner, .list, .sound] : [])
            }
            return
        }
        // Present this one scheduled generic reminder, never create another one.
        completionHandler(notification.request.identifier.hasPrefix("simpleledger.daily.") ? [.banner, .sound] : [])
    }
}
