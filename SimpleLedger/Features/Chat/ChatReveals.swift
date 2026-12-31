import Foundation
import Observation

/// Which replies of the chat are still appearing. Only a reply that was added
/// while the chat was being looked at is ever in here, so nothing plays again
/// after a launch, another entry or scrolling back.
@MainActor
@Observable
final class ChatReveals {
    enum Phase { case waiting, running, done }

    /// In the order they stand in the chat; the first one runs.
    private(set) var queue: [String] = []
    /// Those already allowed to appear, the next one overlaps the one before.
    private var started: Set<String> = []
    /// Sentences of the user that have just been sent.
    @ObservationIgnored private var arrivals: Set<String> = []
    /// How long each reply may take, so several together stay within the limit.
    @ObservationIgnored private var longest: [String: Double] = [:]
    /// What the chat showed last; nil before anything was read.
    @ObservationIgnored private var known: Set<String>?
    /// The chat is on screen and the app in front.
    @ObservationIgnored private(set) var isWatched = false
    @ObservationIgnored private var limit: Task<Void, Never>?

    /// Always 1 outside UI tests.
    static var slowdown: Double {
        #if DEBUG
        StageChatTestSupport.slowdown
        #else
        1
        #endif
    }

    var isBusy: Bool { !queue.isEmpty }

    func phase(_ id: String) -> Phase {
        guard queue.contains(id) else { return .done }
        return started.contains(id) ? .running : .waiting
    }

    func longest(for id: String) -> Double { longest[id] ?? ChatMotion.longestReply }

    /// Leaving the chat or the app shows everything that was still appearing.
    func watch(_ isWatched: Bool) {
        #if DEBUG
        let isWatched = isWatched && !StageChatTestSupport.hasNoMotion
        #endif
        self.isWatched = isWatched
        guard !isWatched else { return }
        finishAll()
        arrivals = []
    }

    /// Compares what is shown now with what was shown before.
    func update(_ items: [ChatTimeline.Item], isQuiet: Bool = false) {
        let ids = Set(items.map(\.id))
        defer { known = ids }
        if !queue.isEmpty, !Set(queue).isSubset(of: ids) {
            queue.removeAll { !ids.contains($0) }
            if queue.isEmpty { limit?.cancel() } else { startNext() }
        }
        // Older notes that come in above what was there are not new.
        guard let known, isWatched, !isQuiet,
              let top = items.firstIndex(where: { !$0.isDay && known.contains($0.id) }) ?? (known.isEmpty ? nil : items.startIndex)
        else { return }
        let added = items[top...].filter { !known.contains($0.id) }
        arrivals.formUnion(added.filter(\.isFromUser).map(\.id))
        add(added.filter(\.isReply).map(\.id))
    }

    /// Already on screen in another form, e.g. a question that was answered.
    func keepQuiet(_ id: String) { known?.insert(id) }

    private func add(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids { longest[id] = ChatMotion.longestReply / Double(ids.count) }
        queue += ids
        startNext()
        // Whatever happens to the views, the chat never stays blocked.
        limit?.cancel()
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds((ChatMotion.longestReply + 1) * Self.slowdown))
            if !Task.isCancelled { self?.finishAll() }
        }
    }

    private func startNext() {
        if let first = queue.first(where: { !started.contains($0) }), started.isDisjoint(with: queue) { started.insert(first) }
    }

    /// The last line of a reply has begun: the next reply may follow.
    func advance(after id: String) {
        guard let index = queue.firstIndex(of: id), index + 1 < queue.count else { return }
        started.insert(queue[index + 1])
    }

    func finish(_ id: String) {
        queue.removeAll { $0 == id }
        started.remove(id)
        longest[id] = nil
        startNext()
        if queue.isEmpty { limit?.cancel() }
    }

    /// Tapped, or no longer looked at.
    func finishAll() {
        limit?.cancel()
        queue = []
        started = []
        longest = [:]
    }

    /// True once for a sentence that was just sent.
    func isArriving(_ id: String) -> Bool { arrivals.contains(id) }
    func arrived(_ id: String) { arrivals.remove(id) }
}

extension ChatTimeline.Item {
    fileprivate var isDay: Bool { if case .day = self { true } else { false } }

    /// The user's own sentences, choices and pasted answers.
    var isFromUser: Bool {
        switch self {
        case .message: true
        case .talk(let line): line.isFromUser
        default: false
        }
    }

    /// What 简记 says.
    var isReply: Bool {
        switch self {
        case .day, .message: false
        case .talk(let line): !line.isFromUser
        case .posted, .question, .card: true
        }
    }
}

private extension ChatTalkLine {
    var isFromUser: Bool {
        switch kind {
        case .chosen, .answer, .pasted, .reply: true
        default: false
        }
    }
}
