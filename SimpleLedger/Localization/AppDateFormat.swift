import Foundation

/// 英文本地化 阶段 4 (2026-12-06, 用户要求): on-screen dates follow the system
/// language and region. In Chinese the app keeps its exact Chinese patterns
/// ("M月d日" etc.), so Chinese screens look as before; in any other language the
/// pattern becomes a template that the system lays out for that locale.
/// Always the Singapore calendar and time zone (`LedgerTransaction.transactionCalendar`).
nonisolated enum AppDateFormat {
    static func string(_ date: Date, _ chinesePattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        if usesChinese {
            formatter.locale = Locale(identifier: "zh_Hans_SG")
            formatter.dateFormat = chinesePattern
        } else {
            formatter.locale = .current
            formatter.setLocalizedDateFormatFromTemplate(template(for: chinesePattern))
        }
        return formatter.string(from: date)
    }

    /// True when the app is showing its Chinese strings.
    static var usesChinese: Bool { AppText.isChinese }

    /// "M月d日 EEEE" → "MMMMdEEEE"; "M月d日 HH:mm" → "MMMdjmm"; "yyyy年" → "y".
    static func template(for pattern: String) -> String {
        let hasDay = pattern.contains("d")
        let hasWeekday = pattern.contains("E")
        var result = ""
        if pattern.contains("y") { result += "y" }
        if pattern.contains("M") { result += hasDay ? (hasWeekday ? "MMMM" : "MMM") : "MMMM" }
        if hasDay { result += "d" }
        if hasWeekday { result += "EEEE" }
        if pattern.contains("H") { result += "jmm" }
        return result
    }
}
