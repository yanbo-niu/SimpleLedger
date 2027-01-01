import Foundation
import Observation
import SwiftData

/// 3.1「其他 AI」的整个流程（用户 2026-12-12 确认）：
/// 1. 轻点「其他 AI」：提示词直接写进剪贴板，开始 30 分钟等待（`OtherAIWaiting`）；
/// 2. 等待期间 App 每次回到前台、剪贴板换过内容时读一次（`checkClipboard`）；
/// 3. 是简记要的 CSV：放进待确认、原文已转录、结束等待，并请界面切到「待确认」；
///    不是：只提示，什么都不加，继续等到 30 分钟结束；
/// 4. 设置 › 导入的「从剪贴板粘贴」（`pasteNow`）效果和第 3 步一样，不看是否在等待。
/// 界面只读 `toast`、`opensReview`；不在这里做任何账目计算。
@MainActor
@Observable
final class OtherAITranscription {
    static let shared = OtherAITranscription()

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        let message: String
        let isWarning: Bool
    }

    /// The latest result to show; the page that shows it clears it.
    var toast: Toast?
    /// 3.6: which rows could not be added and why; an alert shows it until closed.
    var problemReport: String?
    /// Set when rows were added: the app opens History › 待确认, then clears it.
    var opensReview = false
    /// The main History page is on screen and shows the toast itself.
    var historyIsVisible = false

    @ObservationIgnored var clipboard: any OtherAIClipboard
    @ObservationIgnored var waiting: OtherAIWaiting

    init(clipboard: (any OtherAIClipboard)? = nil, waiting: OtherAIWaiting? = nil) {
        #if DEBUG
        self.clipboard = clipboard ?? Stage32OtherAITestSupport.makeClipboard() ?? SystemClipboard()
        #else
        self.clipboard = clipboard ?? SystemClipboard()
        #endif
        self.waiting = waiting ?? OtherAIWaiting()
    }

    /// Copies the prompt for these untranscribed notes and starts waiting.
    /// Returns false (nothing copied) when none of them can be read.
    @discardableResult
    func copyPrompt(noteIDs: Set<UUID>, in container: ModelContainer, now: Date = .now) -> Bool {
        let context = ModelContext(container)
        guard let entries = try? context.fetch(FetchDescriptor<RawEntry>()),
              let groups = try? AccountStore.groups(in: container) else { return false }
        // 3.15: a note comes with its replies, also when only one of them was chosen.
        let links = LinkedNotes.replies(in: container)
        let open = Set(entries.filter { $0.status == .notTranscribed || $0.status == .failed }.map(\.id))
        let notes = entries
            .filter { entry in noteIDs.contains { LinkedNotes.root(of: $0, replies: links, open: open) == entry.id } }
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap { entry -> OtherAIPrompt.Note? in
                guard let thread = try? LinkedNotes.thread(of: entry.id, replies: links, in: context).map({ RawEntrySourceSnapshot($0) }),
                      thread.first?.id == entry.id else { return nil }
                return OtherAIPrompt.Note(RawEntrySourceSnapshot(thread: thread, replies: links))
            }
        guard !notes.isEmpty else { return false }
        let prompt = OtherAIPrompt.text(notes: notes, allNoteIDs: entries.map(\.id), accounts: groups)
        clipboard.write(prompt)
        waiting.start(changeCount: clipboard.changeCount, now: now)
        return true
    }

    /// On every return to the foreground. Reads only inside the 30 minutes and
    /// only once per clipboard change.
    func checkClipboard(in container: ModelContainer, now: Date = .now) {
        guard waiting.claim(changeCount: clipboard.changeCount, now: now) else { return }
        // Nothing to read (an image, or emptied): stay quiet and keep waiting.
        guard clipboard.hasStrings, let text = clipboard.string() else { return }
        handle(text, in: container)
    }

    /// Settings › 导入 › 从剪贴板粘贴: read now, whatever the waiting state.
    func pasteNow(in container: ModelContainer) {
        guard clipboard.hasStrings, let text = clipboard.string() else {
            toast = Toast(message: Self.invalidMessage, isWarning: true)
            return
        }
        handle(text, in: container)
    }

    private func handle(_ text: String, in container: ModelContainer) {
        let outcome: OtherAIImport.Outcome
        do {
            outcome = try OtherAIImport.run(text, in: container)
        } catch {
            toast = Toast(message: String(localized: "没能保存，没有加入任何记录，请再试一次。"), isWarning: true)
            return
        }
        switch outcome {
        case .invalid:
            toast = Toast(message: Self.invalidMessage, isWarning: true)
        case let .done(result):
            toast = Toast(message: Self.message(result), isWarning: result.addedRows == 0)
            problemReport = Self.problemReport(result)
            if result.addedRows > 0 {
                waiting.end()
                opensReview = true
            }
        }
    }

    /// "第 3 行（麻辣香锅 9.3新币）：……", one line per problem, then what to do.
    static func problemReport(_ result: OtherAIImport.Result) -> String? {
        guard !result.problems.isEmpty else { return nil }
        var lines = problemLines(result)
        if result.editedNotes > 0 {
            lines.append(String(localized: "改过的原文还在「未转录」，请重新点「其他 AI」复制提示词。"))
        }
        if result.problems.contains(where: { $0.reason != .noteEdited }) {
            lines.append(String(localized: "这些原文还在「未转录」，可以重新转录，或请 AI 改好这几行再粘贴。"))
        }
        return lines.joined(separator: "\n")
    }

    /// One line per problem, without what to do; also shown in Beta 版's chat.
    static func problemLines(_ result: OtherAIImport.Result) -> [String] {
        let shown = 6
        var lines = result.problems.prefix(shown).map { problem in
            let reason = switch problem.reason {
            case .extraCells: String(localized: "格子比表头多，多半是内容里的逗号没加引号")
            case .brokenQuote: String(localized: "引号没有配对")
            case .unsupportedCurrency: String(localized: "简记不支持这个币种")
            case .unreadable: String(localized: "内容读不出来")
            case .noteEdited: String(localized: "原文在复制提示词之后改过，或者多了、少了回复")
            }
            return if let note = problem.note {
                String(localized: "第 \(problem.row) 行（\(note)）：\(reason)")
            } else {
                String(localized: "第 \(problem.row) 行：\(reason)")
            }
        }
        if result.problems.count > shown {
            lines.append(String(localized: "另有 \(result.problems.count - shown) 行"))
        }
        return lines
    }

    static var invalidMessage: String {
        String(localized: "剪贴板里的内容不是简记要的格式，没有加入任何记录。")
    }

    /// 06b, plus what was left out, in one line.
    static func message(_ result: OtherAIImport.Result) -> String {
        var parts: [String] = []
        if result.addedRows > 0 {
            parts.append(String(localized: "已加入待确认 \(result.addedRows) 笔，原文已转录"))
        } else {
            parts.append(String(localized: "没有加入任何记录"))
        }
        if result.skippedRows > 0 {
            parts.append(String(localized: "\(result.skippedRows) 笔跳过（原文已处理或找不到）"))
        }
        if result.unsupportedCurrencyNotes > 0 {
            parts.append(String(localized: "\(result.unsupportedCurrencyNotes) 条原文没加入（币种不支持）"))
        }
        if result.unreadableNotes > 0 {
            parts.append(String(localized: "\(result.unreadableNotes) 条原文没加入（内容读不出来）"))
        }
        if result.editedNotes > 0 {
            parts.append(String(localized: "\(result.editedNotes) 条原文没加入（原文改过）"))
        }
        return parts.joined(separator: AppText.comma)
    }
}
