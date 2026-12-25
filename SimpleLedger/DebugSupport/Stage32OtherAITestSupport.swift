#if DEBUG
import Foundation

/// UI tests of 3.1「其他 AI」: a stand-in clipboard, so a test can "come back
/// with the AI's answer" without the system Allow Paste prompt.
/// `-stage32-clipboard-return <text>`: about a second after the prompt is
/// copied, the clipboard changes to <text>; "{NOTE}" in it becomes the first
/// note id of the copied prompt. The copied prompt is kept for assertions.
enum Stage32OtherAITestSupport {
    static func makeClipboard() -> (any OtherAIClipboard)? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-stage32-clipboard-return"), index + 1 < arguments.count else {
            return nil
        }
        return FakeClipboard(returnText: arguments[index + 1])
    }

    @MainActor
    final class FakeClipboard: OtherAIClipboard {
        let returnText: String
        private(set) var written: String?
        private var writes = 0
        private var writtenAt: Date?

        init(returnText: String) { self.returnText = returnText }

        /// The answer "arrives" once the user has had time to leave the app.
        private var answered: Bool { writtenAt.map { Date.now.timeIntervalSince($0) > 1 } ?? false }

        var changeCount: Int { writes + (answered ? 1 : 0) }
        var hasStrings: Bool { written != nil }

        func string() -> String? {
            guard answered, let written else { return written }
            let note = written.range(of: "\\[N[0-9A-F-]+\\]", options: .regularExpression)
                .map { String(written[$0].dropFirst().dropLast()) } ?? ""
            return returnText.replacingOccurrences(of: "{NOTE}", with: note)
                .replacingOccurrences(of: "\\n", with: "\n")
        }

        func write(_ text: String) {
            written = text
            writes += 1
            writtenAt = .now
        }
    }
}
#endif
