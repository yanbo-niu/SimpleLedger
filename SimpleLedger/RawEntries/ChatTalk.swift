import Foundation

/// One line of the talk about how to transcribe (Beta 版). Kept in memory
/// only; the notes and records it is about are saved on their own.
struct ChatTalkLine: Identifiable, Equatable {
    enum Way: CaseIterable { case api, otherAI, later }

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
    }

    let id = UUID()
    let kind: Kind
    /// The notes it is about.
    let noteIDs: Set<UUID>
    var date = Date.now

    /// The card and "已记 N 笔" of these notes come after this line.
    var bringsResults: Bool { kind == .chosen(.api) || kind == .answer }
}
