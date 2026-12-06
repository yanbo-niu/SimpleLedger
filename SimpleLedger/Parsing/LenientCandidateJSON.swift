import Foundation

/// Providers without strict schema output (DeepSeek, Claude) are asked for JSON
/// by prompt only. This turns their text into the exact shape the strict local
/// validator expects: it extracts the first JSON object (ignoring code fences
/// and surrounding prose), fills absent optional fields with "unknown" values
/// (null / empty list, never 0) and drops unknown keys. It never invents an
/// amount, date or account; the full local validation still runs afterwards.
enum LenientCandidateJSON {
    static func normalize(_ text: String) throws -> Data {
        guard let object = extractObject(from: text),
              let root = try? JSONSerialization.jsonObject(with: Data(object.utf8)) as? [String: Any],
              let rows = root["candidates"] as? [Any] else {
            throw ParsingError.invalidResponse
        }
        var ambiguities = cleanTexts(root["ambiguities"])
        var candidates: [[String: Any]] = []
        var dropped = 0
        for row in rows {
            if let value = (row as? [String: Any]).flatMap({ candidate($0) }) {
                candidates.append(value)
            } else {
                dropped += 1
            }
        }
        if dropped > 0 {
            ambiguities.append("有 \(dropped) 笔候选内容不完整，已略过，请对照原文补充。")
        }
        var result: [String: Any] = ["candidates": candidates, "ambiguities": ambiguities]
        if let summary = root["summary"] as? String { result["summary"] = summary }
        return try JSONSerialization.data(withJSONObject: result)
    }

    // MARK: - Field cleaning (提示词 1.0, 2026-12-06, 用户确认)

    /// Tidies one candidate row of a live 3.0 response before the strict
    /// schema check, so an oddly written field empties only that field instead
    /// of failing the whole memo: amounts like "5.8元"／"S$5.8"／"1,200" become
    /// plain decimal strings (text only, never floating point) and an amount
    /// that still cannot be read becomes null; dates like "2026/11/5" become
    /// yyyy-MM-dd; unknown type/category/payment values become null; a currency
    /// code outside the currency table moves to `unsupportedCurrencyText`;
    /// over-long texts are cut to the schema limits. Only keys already present
    /// are touched; nothing is invented.
    static func cleanRow(_ input: [String: Any]) -> [String: Any] {
        var row = input
        if row.keys.contains("actualAmount") { row["actualAmount"] = cleanMoney(row["actualAmount"]) ?? NSNull() }
        if let rows = row["movements"] as? [Any] {
            row["movements"] = rows.prefix(2).compactMap { $0 as? [String: Any] }.map { movement -> [String: Any] in
                var value = movement
                value["deltaAmount"] = cleanMoney(movement["deltaAmount"]) ?? NSNull()
                if !(movement["accountID"] is String) || (movement["accountID"] as? String).map({ $0.count > 36 }) == true {
                    value["accountID"] = NSNull()
                }
                return value
            }
        }
        if row.keys.contains("transactionDate") { row["transactionDate"] = cleanDate(row["transactionDate"]) ?? NSNull() }
        for (key, allowed) in [("type", TransactionType.allCases.map(\.rawValue)),
                               ("category", TransactionCategory.allCases.map(\.rawValue)),
                               ("paymentMethod", PaymentMethod.allCases.map(\.rawValue))] where row.keys.contains(key) {
            row[key] = text(row[key]).flatMap { allowed.contains($0) ? $0 : nil } ?? NSNull()
        }
        if row.keys.contains("amountBasis"),
           text(row["amountBasis"]).flatMap(CandidateAmountBasis.init(rawValue:)) == nil {
            row["amountBasis"] = row["actualAmount"] is String ? "sgd" : "unknown"
        }
        for key in ["currency", "toCurrency"] where row.keys.contains(key) {
            guard let code = text(row[key])?.uppercased() else { row[key] = NSNull(); continue }
            if CurrencyTable.currency(code) != nil {
                row[key] = code
            } else {
                // Not a table currency: never guess one; the validator fails this memo.
                if text(row["unsupportedCurrencyText"]) == nil { row["unsupportedCurrencyText"] = code }
                row[key] = NSNull()
            }
        }
        for key in ["currencyText", "toCurrencyText", "unsupportedCurrencyText"] where row.keys.contains(key) {
            row[key] = text(row[key]).flatMap { $0.unicodeScalars.count <= 32 ? $0 : nil } ?? NSNull()
        }
        for (key, limit) in [("merchantOrLocation", 512), ("notes", 2048)] where row.keys.contains(key) {
            row[key] = text(row[key]).map { cut($0, limit) } ?? NSNull()
        }
        if row.keys.contains("sourceExcerpt") || row.keys.contains("description") {
            let excerpt = text(row["sourceExcerpt"]).map { cut($0, 4000) }
            let title = text(row["description"]).map { cut($0, 1024) } ?? excerpt.map { cut($0, 1024) }
            row["sourceExcerpt"] = excerpt ?? title ?? "记录"
            row["description"] = title ?? "记录"
        }
        if row.keys.contains("ambiguities") { row["ambiguities"] = cleanTexts(row["ambiguities"]) }
        return row
    }

    /// Doubts: blanks dropped, at most 16 of at most 512 characters.
    static func cleanTexts(_ value: Any?) -> [String] {
        Array(strings(value).prefix(16)).map { cut($0, 512) }
    }

    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.unicodeScalars.count > limit else { return text }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: text.unicodeScalars.prefix(limit))
        return String(view)
    }

    /// Decimal text only: drops currency words, symbols, units, spaces and
    /// thousands separators around the number, keeps one sign, the digits and
    /// one point. More than two decimals, or words between digits ("1块2"),
    /// are not guessed or rounded: the amount becomes unknown (nil).
    static func cleanMoney(_ value: Any?) -> String? {
        guard let raw = money(value) else { return nil }
        let characters = Array(raw)
        guard let first = characters.firstIndex(where: \.isASCIIDigit),
              let last = characters.lastIndex(where: \.isASCIIDigit) else { return nil }
        var sign = ""
        for character in characters[..<first] {
            if "-−－".contains(character) { sign = "-" }
            else if "+＋".contains(character), sign.isEmpty { sign = "+" }
        }
        var digits = ""
        for character in characters[first...last] {
            if character.isASCIIDigit { digits.append(character) }
            else if ".。．".contains(character) { digits.append(".") }
            else if !",，_ \u{00A0}".contains(character) { return nil }
        }
        let result = sign + digits
        guard result.range(of: "^[+-]?[0-9]+(\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
              digits.count <= 22 else { return nil }
        return result
    }

    /// yyyy-MM-dd from "2026-11-05", "2026/11/5", "2026.11.05" or "2026年11月5日".
    static func cleanDate(_ value: Any?) -> String? {
        guard let raw = text(value) else { return nil }
        let parts = raw.split(whereSeparator: { !$0.isASCIIDigit }).map(String.init)
        guard parts.count == 3, parts[0].count == 4, parts[1].count <= 2, parts[2].count <= 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// The first balanced `{…}` in the text, respecting JSON string escapes.
    static func extractObject(from text: String) -> String? {
        let scalars = Array(text.unicodeScalars)
        guard let start = scalars.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        for index in start..<scalars.count {
            let scalar = scalars[index]
            if inString {
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" { inString = false }
                continue
            }
            switch scalar {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 {
                    var view = String.UnicodeScalarView()
                    view.append(contentsOf: scalars[start...index])
                    return String(view)
                }
            default: break
            }
        }
        return nil
    }

    private static let nullableTextKeys = ["transactionDate", "type", "category", "paymentMethod",
                                           "merchantOrLocation", "notes"]

    /// Returns nil when the row has neither a description nor a source excerpt.
    private static func candidate(_ row: [String: Any]) -> [String: Any]? {
        let description = text(row["description"])
        let excerpt = text(row["sourceExcerpt"])
        guard let title = description ?? excerpt else { return nil }
        var value: [String: Any] = ["description": title, "sourceExcerpt": excerpt ?? title,
                                    "ambiguities": strings(row["ambiguities"])]
        for key in nullableTextKeys { value[key] = text(row[key]) ?? NSNull() }
        let actual = money(row["actualAmount"])
        value["actualAmount"] = actual ?? NSNull()
        // Amounts are SGD unless the model says otherwise (same rule as the prompt).
        value["amountBasis"] = text(row["amountBasis"]) ?? (actual == nil ? "unknown" : "sgd")
        // 3.0: the currency fields pass through but are never invented; a row
        // without them fails the live check and gets the usual resend.
        if row.keys.contains("currency") || row.keys.contains("currencyText") {
            let code = text(row["currency"])?.uppercased()
            value["currency"] = code ?? NSNull()
            value["currencyText"] = text(row["currencyText"]) ?? NSNull()
            // 提示词 1.0: optional exchange and unsupported-currency fields.
            for key in ["toCurrency", "toCurrencyText", "unsupportedCurrencyText"] where row.keys.contains(key) {
                value[key] = text(row[key]) ?? NSNull()
            }
        }
        let movements = (row["movements"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        value["movements"] = movements.map { movement -> [String: Any] in
            ["accountID": text(movement["accountID"]) ?? NSNull(),
             "deltaAmount": money(movement["deltaAmount"]) ?? NSNull()]
        }
        return value
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Amounts must be decimal strings. A bare JSON number is only rewritten to
    /// its literal text; the exact cent parser and pattern check still apply,
    /// so no floating-point arithmetic happens on money.
    private static func money(_ value: Any?) -> String? {
        if let string = text(value) { return string }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.stringValue
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { text($0) }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
