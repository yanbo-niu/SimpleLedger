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
        var ambiguities = strings(root["ambiguities"])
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
