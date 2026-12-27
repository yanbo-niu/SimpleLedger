import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// The raw entry IDs of the latest transcription run, kept in a small file
/// (not the database) so a run can still finish and report after the app was
/// relaunched by the system. Losing the file only skips the completion notice.
enum TranscriptionBatchStore {
    private struct Batch: Codable {
        let sourceIDs: [UUID]
        let startedAt: Date
    }

    static var url: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Transcription/batch.json")
    }

    static func begin(sourceIDs: [UUID]) {
        let batch = Batch(sourceIDs: sourceIDs, startedAt: .now)
        guard let data = try? JSONEncoder().encode(batch) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Progress of the stored run: finished / total, or nil without a run.
    static func progress(in container: ModelContainer) -> (done: Int, total: Int)? {
        guard let batch = load(), let entries = try? entries(batch.sourceIDs, in: container) else { return nil }
        let processing = entries.filter { $0.status == .processing }.count
        guard processing > 0 else { return nil }
        return (batch.sourceIDs.count - processing, batch.sourceIDs.count)
    }

    /// When no entry of the run is still processing, clears the run and, if the
    /// app is not in the foreground, posts one completion notification.
    static func finishIfDone(in container: ModelContainer, notify: Bool = true) {
        guard let batch = load(), let entries = try? entries(batch.sourceIDs, in: container) else { return }
        guard !entries.contains(where: { $0.status == .processing }) else { return }
        try? FileManager.default.removeItem(at: url)
        guard notify, UIApplication.shared.applicationState != .active else { return }
        let pending = entries.filter { $0.status == .needsReview }.count
        let failed = entries.filter { $0.status == .failed }.count
        TranscriptionCompletionNotifier.post(total: batch.sourceIDs.count, pending: pending, failed: failed)
    }

    private static func load() -> Batch? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Batch.self, from: data)
    }

    private static func entries(_ ids: [UUID], in container: ModelContainer) throws -> [RawEntry] {
        let wanted = Set(ids)
        return try ModelContext(container).fetch(FetchDescriptor<RawEntry>()).filter { wanted.contains($0.id) }
    }
}

enum TranscriptionCompletionNotifier {
    nonisolated static let identifier = "simpleledger.transcription.completed"

    /// The system shows its permission prompt only once; later calls do nothing.
    static func requestPermissionIfNeeded() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    static func chatBody(total: Int, pending: Int, failed: Int) -> String {
        failed > 0
            ? String(localized: "共 \(total) 条记录，\(pending) 条待确认，\(failed) 条未成功。在“记录”里点“同意”后才会入账。")
            : String(localized: "共 \(total) 条记录，\(pending) 条待确认。在“记录”里点“同意”后才会入账。")
    }

    static func post(total: Int, pending: Int, failed: Int) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "转录完成")
        // The notification names the page of the interface in use.
        let inChat = InterfaceSettings.shared.style == .beta
        content.body = inChat ? chatBody(total: total, pending: pending, failed: failed) : failed > 0
            ? String(localized: "共 \(total) 条记录，\(pending) 条待确认，\(failed) 条未成功。待确认的候选需在“历史记录”中确认后才会入账。")
            : String(localized: "共 \(total) 条记录，\(pending) 条待确认。待确认的候选需在“历史记录”中确认后才会入账。")
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
