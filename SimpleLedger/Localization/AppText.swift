import Foundation

// =====================================================================
// MARK: - 本地化：存库文字与显示文字（英文本地化阶段 2）
//
// 界面文字一律用 String(localized:)／LocalizedStringKey，开发语言是简体中文，
// 中文原句就是 Localizable.xcstrings 里的键。
//
// 有些中文句子是 App 自己写进数据库或本机文件的（候选提示 CandidateIssueText、
// 转录失败原因、旧交易复核说明等），代码还会拿它们做比对，已存进手机的值不能变。
// 这类句子：
// - 存的时候用 `AppText.stored("…")`：得到的永远是中文原句（与以前完全一样），
//   同时让这句话进入字符串目录，便于翻译；
// - 显示的时候用 `AppText.display(存的文字)`：是目录里的句子就换成当前语言，
//   不是（用户或 AI 写的内容）就原样显示。
// =====================================================================

nonisolated enum AppText {
    /// The Chinese source text of a literal, for values written to storage.
    /// Only for literals without interpolation: the key is then exactly the
    /// literal, so stored values never depend on the current language.
    static func stored(_ resource: LocalizedStringResource) -> String {
        resource.key
    }

    /// Shows a stored app-written sentence in the current language. Text that
    /// is not in the string catalog (user or AI content) is returned unchanged.
    static func display(_ stored: String) -> String {
        let translated = Bundle.main.localizedString(forKey: stored, value: missing, table: nil)
        if translated != missing { return translated }
        for template in templates {
            if let text = template.fill(from: stored) { return text }
        }
        return stored
    }

    static func display(_ stored: String?) -> String? {
        stored.map { display($0) }
    }

    /// True when the app is showing its Chinese strings (阶段 4: dates, CSV).
    static var isChinese: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? true
    }

    /// Punctuation for joining shown pieces of text (阶段 5): Chinese marks in
    /// Chinese, English ones otherwise. Not for stored text.
    static var comma: String { isChinese ? "，" : ", " }
    static var listComma: String { isChinese ? "、" : ", " }
    static var period: String { isChinese ? "。" : "." }

    /// The English text of a catalog key, whatever the app language; the key
    /// itself when it has none. Used where a file must read the same for every
    /// English user (CSV export and import).
    static func english(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    private static let missing = "\u{0}AppText.missing"

    private static let droppedRows: LocalizedStringResource = "有 \(0) 笔候选内容不完整，已略过，请对照原文补充。"

    /// Stored sentences that contain one number; the catalog key has %lld.
    /// Each must match the sentence the app writes, word for word.
    private static let templates: [StoredTemplate] = [
        // LenientCandidateJSON, 提示词 1.0
        StoredTemplate(key: droppedRows.key),
    ]
}

/// A stored sentence with one integer, e.g. "有 2 笔候选内容不完整…".
nonisolated private struct StoredTemplate {
    let key: String

    func fill(from stored: String) -> String? {
        let parts = key.components(separatedBy: "%lld")
        guard parts.count == 2, stored.hasPrefix(parts[0]), stored.hasSuffix(parts[1]),
              stored.count > parts[0].count + parts[1].count else { return nil }
        let middle = stored.dropFirst(parts[0].count).dropLast(parts[1].count)
        guard let number = Int(middle) else { return nil }
        let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
        return String.localizedStringWithFormat(format, number)
    }
}
