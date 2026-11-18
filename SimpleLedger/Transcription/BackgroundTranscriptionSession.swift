import Foundation
import UIKit

/// Identifies which raw entry attempt a system background request belongs to.
/// It travels in `URLSessionTask.taskDescription`, so a result delivered after
/// the app was relaunched can still be matched to its original attempt token.
nonisolated struct BackgroundTranscriptionTag: Codable, Equatable, Sendable {
    let sourceID: UUID
    let token: UUID
    let provider: String
    let uploadFile: String

    /// Set by the transcriber around one parse call; read by the parser transport.
    @TaskLocal static var current: Attempt?

    struct Attempt: Sendable {
        let sourceID: UUID
        let token: UUID
        let provider: String
    }

    var encoded: String? {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func decode(_ text: String?) -> BackgroundTranscriptionTag? {
        guard let data = text?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// 2.7: every AI transcription request is handed to the system background
/// URLSession. The system keeps it running after the app leaves the foreground
/// or the screen locks, and wakes the app to deliver the response. Only a
/// force quit from the app switcher cancels these requests.
nonisolated final class BackgroundTranscriptionSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Delivery = (BackgroundTranscriptionTag, Result<(Data, URLResponse), Error>) -> Void

    static let shared = BackgroundTranscriptionSession()

    private let lock = NSLock()
    private var session: URLSession?
    private var waiters: [Int: CheckedContinuation<(Data, URLResponse), Error>] = [:]
    private var bodies: [Int: Data] = [:]
    private var tooLarge: Set<Int> = []
    private var undelivered: Set<UUID> = []
    private var finishEvents: (@MainActor @Sendable () -> Void)?
    private var orphanDelivery: Delivery?

    var identifier: String { (Bundle.main.bundleIdentifier ?? "SimpleLedger") + ".transcription" }

    var isActive: Bool { lock.withLock { session != nil } }

    /// Called once at launch, before any delegate event can arrive. Results whose
    /// original in-memory request no longer exists go to `orphanDelivery`.
    func activate(orphanDelivery: @escaping Delivery) {
        lock.withLock {
            guard session == nil else { return }
            self.orphanDelivery = orphanDelivery
            let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
            configuration.httpMaximumConnectionsPerHost = 3
            configuration.timeoutIntervalForRequest = 180
            configuration.timeoutIntervalForResource = 30 * 60
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        }
    }

    /// The system calls this when it wakes the app only for this session.
    func handleEvents(completion: @escaping @MainActor @Sendable () -> Void) {
        lock.withLock { finishEvents = completion }
        // Events may already have been delivered to the session created at launch.
        Task {
            guard let session = lock.withLock({ session }) else { return }
            let running = await session.allTasks.contains { $0.state == .running }
            let finish: (@MainActor @Sendable () -> Void)? = lock.withLock {
                guard !running, undelivered.isEmpty else { return nil }
                defer { finishEvents = nil }
                return finishEvents
            }
            if let finish { DispatchQueue.main.async(execute: finish) }
        }
    }

    /// Tokens of requests the system is still running, possibly started by an
    /// earlier process. Recovery must not mark these attempts as interrupted.
    func liveTokens() async -> Set<UUID> {
        guard let session = lock.withLock({ session }) else { return [] }
        let tasks = await session.allTasks
        return Set(tasks.filter { $0.state == .running || $0.state == .suspended }
            .compactMap { BackgroundTranscriptionTag.decode($0.taskDescription)?.token })
    }

    func send(_ request: URLRequest, tag attempt: BackgroundTranscriptionTag.Attempt) async throws -> (Data, URLResponse) {
        guard let session = lock.withLock({ session }) else { throw ParsingError.requestFailed }
        // Background sessions upload only from a file. The file holds the memo
        // text, so it is protected, kept in the app's own caches and deleted
        // as soon as the request finishes.
        let name = UUID().uuidString + ".json"
        let file = Self.uploadDirectory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: Self.uploadDirectory, withIntermediateDirectories: true)
            try (request.httpBody ?? Data()).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw ParsingError.requestFailed
        }
        var upload = request
        upload.httpBody = nil
        let tag = BackgroundTranscriptionTag(sourceID: attempt.sourceID, token: attempt.token,
                                             provider: attempt.provider, uploadFile: name)
        let task = session.uploadTask(with: upload, fromFile: file)
        task.taskDescription = tag.encoded
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { waiters[task.taskIdentifier] = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// The caller finished handling the delivered result of this attempt.
    func acknowledgeDelivery(token: UUID) {
        let finish: (@MainActor @Sendable () -> Void)? = lock.withLock {
            guard undelivered.remove(token) != nil, undelivered.isEmpty else { return nil }
            defer { finishEvents = nil }
            return finishEvents
        }
        if let finish { DispatchQueue.main.async(execute: finish) }
    }

    static var uploadDirectory: URL {
        URL.cachesDirectory.appendingPathComponent("TranscriptionUploads", isDirectory: true)
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let status = (dataTask.response as? HTTPURLResponse)?.statusCode
        // Rejected requests keep only a small body for local classification;
        // other non-success bodies are never needed.
        let limit = status == 200 ? ParsingContract.maximumResponseBytes
            : (status == 400 || status == 422 ? 16_384 : 0)
        let overflow: Bool = lock.withLock {
            let id = dataTask.taskIdentifier
            var body = bodies[id] ?? Data()
            if body.count + data.count > limit {
                if status == 200 { tooLarge.insert(id); return true }
                body.append(data.prefix(max(0, limit - body.count)))
            } else {
                body.append(data)
            }
            bodies[id] = body
            return false
        }
        if overflow { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let tag = BackgroundTranscriptionTag.decode(task.taskDescription)
        if let tag {
            try? FileManager.default.removeItem(at: Self.uploadDirectory.appendingPathComponent(tag.uploadFile))
        }
        let (waiter, body, overflow, orphan): (CheckedContinuation<(Data, URLResponse), Error>?, Data, Bool, Delivery?) = lock.withLock {
            let id = task.taskIdentifier
            defer { bodies[id] = nil; tooLarge.remove(id) }
            let waiter = waiters.removeValue(forKey: id)
            if let tag, waiter != nil || orphanDelivery != nil { undelivered.insert(tag.token) }
            return (waiter, bodies[id] ?? Data(), tooLarge.contains(id), orphanDelivery)
        }
        let result: Result<(Data, URLResponse), Error>
        if overflow {
            result = .failure(ParsingError.responseTooLarge)
        } else if let error {
            result = .failure(error)
        } else if let response = task.response {
            result = .success((body, response))
        } else {
            result = .failure(ParsingError.invalidResponse)
        }
        if let waiter {
            switch result {
            case .success(let value): waiter.resume(returning: value)
            case .failure(let error): waiter.resume(throwing: error)
            }
        } else if let tag, let orphan {
            orphan(tag, result)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let finish: (@MainActor @Sendable () -> Void)? = lock.withLock {
            guard undelivered.isEmpty else { return nil }
            defer { finishEvents = nil }
            return finishEvents
        }
        if let finish { DispatchQueue.main.async(execute: finish) }
    }
}

/// Keeps a short grace period when the app leaves the foreground mid-run, so
/// local saving of a just-arrived result can finish. It never starts requests.
@MainActor
final class TranscriptionForegroundGuard {
    private var task: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Transcription") { [weak self] in
            // The system background session keeps running; just release the grace time.
            MainActor.assumeIsolated { self?.endGraceTime() }
        }
    }

    func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        endGraceTime()
    }

    private func endGraceTime() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
