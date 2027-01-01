import Foundation

// =====================================================================
// MARK: - 币种表和所在地表（3.0，唯一集中处）
//
// ★ 想新增币种或所在地，只改这个文件里的两张表。★
// 代码其他地方不得写死币种代码或币种名；AI 提示词、金额输入和显示、
// 账户的可选币种、所在地菜单都从这里读取。
//
// - 币种 `code` 和所在地 `code` 会存进手机数据库，已发布的不能改名或删除，
//   只能在表末尾追加（顺序就是界面上的显示顺序，可以调整）。
// - `decimals` 是该币种允许输入的小数位；金额一律按最小单位存成整数（Int64），
//   不用浮点数。预设币种都是 2 位（日元也允许输入小数，用户确认）。
// - 旧数据（3.0 之前）没有币种和所在地，一律当作 `legacyCode`：SGD／新加坡。
// - 英文本地化：新增币种或所在地时，把中文名同时加进文件末尾的 `catalogNames`，
//   再在 Localizable.xcstrings 里填英文名。
// =====================================================================

nonisolated struct Currency: Hashable, Identifiable, Sendable {
    /// Stored ISO code, e.g. "SGD". Never rename a published code.
    let code: String
    /// Chinese name, e.g. "新币"; also the string-catalog key. CSV and the AI
    /// prompt use it as is; the UI shows `localizedName`.
    let name: String
    /// Common symbol; ambiguous between currencies, so never shown alone.
    let symbol: String
    let decimals: Int
    /// Words the AI may see for this currency (used to build the prompt).
    let aiNames: [String]

    var id: String { code }

    /// On-screen name in the current language.
    var localizedName: String { AppText.display(name) }
}

nonisolated enum CurrencyTable {
    // aiNames 2026-12-07 加英文叫法（英文本地化阶段 4，用户确认）。
    static let all: [Currency] = [
        Currency(code: "SGD", name: "新币", symbol: "S$", decimals: 2,
                 aiNames: ["新币", "新加坡元", "坡币", "SGD", "S$",
                          "Singapore dollar", "Singapore dollars"]),
        Currency(code: "JPY", name: "日元", symbol: "¥", decimals: 2,
                 aiNames: ["日元", "日币", "円", "JPY", "yen"]),
        Currency(code: "CNY", name: "人民币", symbol: "¥", decimals: 2,
                 aiNames: ["人民币", "RMB", "CNY", "软妹币", "yuan", "renminbi"]),
        // 2026-11-21 新增（用户要求）
        Currency(code: "MYR", name: "令吉", symbol: "RM", decimals: 2,
                 aiNames: ["马来西亚令吉", "令吉", "马币", "MYR", "RM", "ringgit"]),
        Currency(code: "TWD", name: "新台币", symbol: "NT$", decimals: 2,
                 aiNames: ["新台币", "台币", "NTD", "NT$", "TWD",
                          "NT dollar", "NT dollars", "Taiwan dollar", "Taiwan dollars"]),
    ]

    /// Records saved before 3.0 have no currency and are SGD.
    static let legacyCode = "SGD"

    static func currency(_ code: String) -> Currency? {
        all.first { $0.code == code }
    }

    /// Unknown stored codes keep their raw text instead of being guessed.
    static func name(_ code: String) -> String {
        currency(code)?.name ?? OutsideCurrencyTable.currency(code)?.chinese ?? code
    }

    /// name(_:) in the current language, for the UI.
    static func localizedName(_ code: String) -> String {
        currency(code)?.localizedName ?? OutsideCurrencyTable.currency(code)?.localizedName ?? code
    }

    static func decimals(_ code: String) -> Int {
        currency(code)?.decimals ?? OutsideCurrencyTable.currency(code)?.decimals ?? 2
    }

    /// Position for sorting; unknown codes go last.
    static func order(_ code: String) -> Int {
        all.firstIndex { $0.code == code } ?? all.count
    }
}

nonisolated struct Location: Hashable, Identifiable, Sendable {
    /// Stored code, e.g. "SG". Never rename a published code.
    let code: String
    /// Chinese name, e.g. "新加坡"; also the string-catalog key. CSV and the AI
    /// prompt use it as is; the UI shows `localizedName`.
    let name: String
    /// Default currency when the user does not say one.
    let defaultCurrency: String

    var id: String { code }

    /// On-screen name in the current language.
    var localizedName: String { AppText.display(name) }
}

nonisolated enum LocationTable {
    static let all: [Location] = [
        Location(code: "SG", name: "新加坡", defaultCurrency: "SGD"),
        Location(code: "JP", name: "日本", defaultCurrency: "JPY"),
        Location(code: "CN", name: "中国", defaultCurrency: "CNY"),
        // 2026-11-21 新增（用户要求）
        Location(code: "MY", name: "马来西亚", defaultCurrency: "MYR"),
        Location(code: "TW", name: "台湾", defaultCurrency: "TWD"),
    ]

    /// Records saved before 3.0 have no location and are Singapore.
    static let legacyCode = "SG"

    static func location(_ code: String) -> Location? {
        all.first { $0.code == code }
    }

    static func name(_ code: String) -> String {
        location(code)?.name ?? code
    }

    /// name(_:) in the current language, for the UI.
    static func localizedName(_ code: String) -> String {
        location(code)?.localizedName ?? code
    }

    /// Puts the table names in the string catalog (they are stored in the
    /// tables as plain Chinese so CSV and the AI prompt never change).
    private static let catalogNames: [LocalizedStringResource] = [
        "新币", "日元", "人民币", "令吉", "新台币",
        "新加坡", "日本", "中国", "马来西亚", "台湾",
    ]
}
