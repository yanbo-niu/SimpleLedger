import Foundation

/// One line of the talk between 简记 and the user (Beta 版): how to
/// transcribe, questions with their answers, and records made with 「＋」.
/// Kept in `ChatTalkStore`; the notes and records themselves are saved on
/// their own and never depend on it.
struct ChatTalkLine: Identifiable, Equatable {
    enum Way: String, CaseIterable { case api, otherAI, later }

    enum Kind: Equatable {
        /// 「这 N 条怎么转录？」
        case ask
        case chosen(Way)
        case noKey
        case copied
        /// The pasted answer; its table is never shown.
        case answer
        /// The start of a pasted text without any records.
        case pasted(String)
        case unreadable
        /// The prompt itself was pasted instead of the answer.
        case stillPrompt
        /// Rows that were left out and why.
        case problems(title: String, details: [String])
        /// An answered question, as it was asked. The open one is not kept:
        /// it follows from what is still missing (`ChatQuestions`).
        case question(String, detail: String?)
        case reply(String)
        /// Records made with 「＋」 in the chat. Only their ids: what is shown
        /// is read from the ledger.
        case recorded([UUID])
        /// 阶段 4: where a day's transport fare is asked ("2026-12-26"). Only
        /// shown while that day still has none.
        case fare(String)
        /// 阶段 4: an actual charge the user did not know yet, by its record.
        /// It can still be answered with a long press.
        case charge(UUID, String)
        /// 3.12: the last waiting sentence was left out with 不记这笔.
        case skipped
    }

    var id = UUID()
    let kind: Kind
    /// The notes it is about.
    let noteIDs: Set<UUID>
    var date = Date.now

    /// The answer of another AI can be pasted under this line.
    var asksForAnswer: Bool {
        switch kind {
        case .copied, .unreadable, .stillPrompt, .problems: true
        default: false
        }
    }

    /// The card and "已记 N 笔" of these notes come after this line.
    var bringsResults: Bool {
        switch kind {
        case .chosen(.api), .answer, .reply: true
        default: false
        }
    }
}

/// What `chat.json` holds.
struct ChatTalkContent: Equatable {
    var lines: [ChatTalkLine] = []
    /// Candidates whose account the user left at 未指定, so it is not asked again.
    var unspecified: Set<UUID> = []
    /// Replies, by the note that is the reply.
    var quotes: [UUID: ChatQuote] = [:]
    /// Records whose actual charge is still to be asked, in order.
    var charges: [UUID] = []
}

/// The sentence a reply is about, as it was then.
struct ChatQuote: Equatable {
    let noteID: UUID
    /// nil: that sentence is gone.
    let text: String?
}

/// `Application Support/Chat/chat.json`, beside the database it belongs to.
/// A missing or damaged file only means fewer lines in the chat.
struct ChatTalkStore {
    static let currentVersion = 1

    /// nil for a store in memory: nothing is written.
    let url: URL?

    static func url(beside store: URL) -> URL {
        store.deletingLastPathComponent().appendingPathComponent("Chat/chat.json")
    }

    /// nil: there is a file that must not be replaced now (not readable at the
    /// moment, or written by a newer version). A damaged one is put aside.
    func load() -> ChatTalkContent? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return ChatTalkContent() }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let content = Self.decode(data) { return content }
        if let header = try? JSONDecoder().decode(Header.self, from: data), header.version > Self.currentVersion { return nil }
        let aside = url.deletingLastPathComponent().appendingPathComponent("chat-damaged.json")
        try? FileManager.default.removeItem(at: aside)
        do { try FileManager.default.moveItem(at: url, to: aside) } catch { return nil }
        return ChatTalkContent()
    }

    @discardableResult
    func save(_ content: ChatTalkContent) -> Bool {
        guard let url, let data = Self.encode(content) else { return url == nil }
        return Self.write(data, to: url)
    }

    static func write(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }

    // MARK: Format (names and meanings are stored: append only)

    private struct Header: Codable { let version: Int }

    private struct File: Codable {
        let version: Int
        let lines: [Line]
        let unspecified: [UUID]
        /// 阶段 3; absent before that.
        var replies: [Reply]?
        /// 阶段 4; absent before that.
        var charges: [UUID]?
    }

    private struct Reply: Codable {
        let note: UUID
        let to: UUID
        var text: String?
    }

    private struct Line: Codable {
        let id: UUID
        let kind: String
        let date: Date
        let notes: [UUID]
        var text: String?
        var details: [String]?
        var records: [UUID]?
    }

    static func encode(_ content: ChatTalkContent) -> Data? {
        try? JSONEncoder().encode(File(version: currentVersion, lines: content.lines.map { line($0) },
                                       unspecified: content.unspecified.sorted { $0.uuidString < $1.uuidString },
                                       replies: content.quotes.sorted { $0.key.uuidString < $1.key.uuidString }
                                           .map { Reply(note: $0.key, to: $0.value.noteID, text: $0.value.text) },
                                       charges: content.charges.isEmpty ? nil : content.charges))
    }

    static func decode(_ data: Data) -> ChatTalkContent? {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.version <= currentVersion else { return nil }
        return ChatTalkContent(lines: file.lines.compactMap { line($0) }, unspecified: Set(file.unspecified),
                               quotes: Dictionary((file.replies ?? []).map { ($0.note, ChatQuote(noteID: $0.to, text: $0.text)) },
                                                  uniquingKeysWith: { _, last in last }),
                               charges: file.charges ?? [])
    }

    private static func line(_ line: ChatTalkLine) -> Line {
        func make(_ kind: String, _ text: String? = nil, details: [String]? = nil, records: [UUID]? = nil) -> Line {
            Line(id: line.id, kind: kind, date: line.date, notes: line.noteIDs.sorted { $0.uuidString < $1.uuidString },
                 text: text, details: details, records: records)
        }
        return switch line.kind {
        case .ask: make("ask")
        case .chosen(let way): make("chosen", way.rawValue)
        case .noKey: make("noKey")
        case .copied: make("copied")
        case .answer: make("answer")
        case .pasted(let start): make("pasted", start)
        case .unreadable: make("unreadable")
        case .stillPrompt: make("stillPrompt")
        case .problems(let title, let details): make("problems", title, details: details)
        case .question(let text, let detail): make("question", text, details: detail.map { [$0] })
        case .reply(let text): make("reply", text)
        case .recorded(let ids): make("recorded", records: ids)
        case .fare(let day): make("fare", day)
        case .charge(let id, let text): make("charge", text, records: [id])
        case .skipped: make("skipped")
        }
    }

    /// nil for a line this version does not know.
    private static func line(_ line: Line) -> ChatTalkLine? {
        let text = line.text ?? ""
        let kind: ChatTalkLine.Kind
        switch line.kind {
        case "ask": kind = .ask
        case "chosen":
            guard let way = ChatTalkLine.Way(rawValue: text) else { return nil }
            kind = .chosen(way)
        case "noKey": kind = .noKey
        case "copied": kind = .copied
        case "answer": kind = .answer
        case "pasted": kind = .pasted(text)
        case "unreadable": kind = .unreadable
        case "stillPrompt": kind = .stillPrompt
        case "problems": kind = .problems(title: text, details: line.details ?? [])
        case "question": kind = .question(text, detail: line.details?.first)
        case "reply": kind = .reply(text)
        case "recorded": kind = .recorded(line.records ?? [])
        case "fare": kind = .fare(text)
        case "charge":
            guard let id = line.records?.first else { return nil }
            kind = .charge(id, text)
        case "skipped": kind = .skipped
        default: return nil
        }
        return ChatTalkLine(id: line.id, kind: kind, noteIDs: Set(line.notes), date: line.date)
    }
}
