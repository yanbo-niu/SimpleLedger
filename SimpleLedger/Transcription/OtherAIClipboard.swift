import UIKit

/// The clipboard as「其他 AI」uses it. Reading `string` shows the system
/// "Allow Paste" prompt unless the user allowed it in Settings; this app never
/// works around it. `changeCount` and `hasStrings` do not show the prompt.
@MainActor
protocol OtherAIClipboard {
    var changeCount: Int { get }
    var hasStrings: Bool { get }
    func string() -> String?
    func write(_ text: String)
}

struct SystemClipboard: OtherAIClipboard {
    var changeCount: Int { UIPasteboard.general.changeCount }
    var hasStrings: Bool { UIPasteboard.general.hasStrings }
    func string() -> String? { UIPasteboard.general.string }
    func write(_ text: String) { UIPasteboard.general.string = text }
}
