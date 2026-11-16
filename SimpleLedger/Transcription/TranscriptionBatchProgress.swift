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
    static let identifier = "simpleledger.transcription.completed"

    /// The system shows its permission prompt only once; later calls do nothing.
    static func requestPermissionIfNeeded() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    static func post(total: Int, pending: Int, failed: Int) {
        let content = UNMutableNotificationContent()
        content.title = "转录完成"
        var body = "共 \(total) 条记录，\(pending) 条待确认"
        if failed > 0 { body += "，\(failed) 条未成功" }
        content.body = body + "。待确认的候选需在“历史记录”中确认后才会入账。"
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// After a force quit cancelled system requests, offers to continue the
/// unfinished entries. Only a tap on “继续转录” sends anything.
@MainActor
@Observable
final class TranscriptionResumePrompt {
    static let shared = TranscriptionResumePrompt()

    private(set) var pendingIDs: [UUID] = []
    private var dismissed: Set<UUID> = []

    func check(in container: ModelContainer) async {
        await RawEntryTranscriber.refreshLiveBackgroundTokens()
        _ = try? RawEntryTranscriber.recoverInterrupted(in: container)
        TranscriptionBatchStore.finishIfDone(in: container, notify: false)
        guard !RawEntryTranscriber.shared.isProcessing else { pendingIDs = []; return }
        let message = WorkflowRecovery.interruptedMessage
        let failed = RawEntryStatus.failed
        let descriptor = FetchDescriptor<RawEntry>(predicate: #Predicate { $0.errorMessage == message })
        let ids = ((try? ModelContext(container).fetch(descriptor)) ?? [])
            .filter { $0.status == failed && $0.transcriptionAttemptID == nil }
            .map(\.id).filter { !dismissed.contains($0) }
        pendingIDs = ids
    }

    func resume(in container: ModelContainer) {
        let ids = Set(pendingIDs)
        pendingIDs = []
        guard !ids.isEmpty else { return }
        Task { await RawEntryTranscriber.shared.transcribe(ids: ids, in: container) }
    }

    func dismiss() {
        dismissed.formUnion(pendingIDs)
        pendingIDs = []
    }
}
