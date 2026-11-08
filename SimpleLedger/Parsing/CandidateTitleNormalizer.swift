import Foundation

/// Conservative, deterministic cleanup of AI candidate titles. It only removes
/// filler/category words, rewrites transport routes as "起点 → 终点", moves a
/// known leading brand into the merchant field and normalizes known spellings.
/// It never invents content: if cleanup would empty the title, the original stays.
/// Applied only when new AI candidates are decoded; stored records are untouched.
enum CandidateTitleNormalizer {
    struct Result: Equatable {
        let title: String
        let merchant: String?
    }

    static func normalize(title rawTitle: String, merchant rawMerchant: String?,
                          category: TransactionCategory?) -> Result {
        let original = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var merchant = rawMerchant.map { canonicalName(collapse($0)) }.flatMap { $0.isEmpty ? nil : $0 }
        var title = collapse(original)

        // Brand/store names belong in merchant, not the title.
        if let current = merchant, let rest = removingPrefix(current, from: title) {
            title = rest
        } else if merchant == nil, let (brand, rest) = leadingKnownBrand(in: title) {
            merchant = brand
            title = rest
        }

        title = strippingFillers(title)
        if category == .transport, let route = route(from: title) { title = route }
        title = canonicalWords(in: title)

        return Result(title: title.isEmpty ? original : title, merchant: merchant)
    }

    // MARK: - Filler and category words

    private static let leadingFillers = ["花钱买了", "花钱买", "购买了", "购买", "买了", "花了", "买"]
    private static let trailingFillers = [
        "的交通支出", "的交通费用", "的交通费", "交通支出", "交通费用", "交通费", "的车费", "车费",
        "的交通", "交通", "的支出", "支出", "的费用", "费用", "的开销", "开销", "的花费", "花费", "的收入", "收入"
    ]

    private static func strippingFillers(_ value: String) -> String {
        var text = value
        // Keep at least two characters so short phrases such as "买单" stay intact.
        for prefix in leadingFillers where text.hasPrefix(prefix) && text.count >= prefix.count + 2 {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        for suffix in trailingFillers where text.hasSuffix(suffix) && text.count > suffix.count {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        if text.hasSuffix("的") && text.count > 1 { text = String(text.dropLast()) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Transport routes

    private static let travelModes = ["坐公交", "坐地铁", "坐车", "打车", "乘车", "搭车"]

    private static func route(from value: String) -> String? {
        var text = value
        for prefix in ["从", "由"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        // "学校往返Boon Lay" / "学校至 Boon Lay 往返" become "学校 ⇄ Boon Lay".
        let isRoundTrip = text.contains("往返")
        if isRoundTrip {
            let parts = text.components(separatedBy: "往返").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return nil }
            text = parts[1].isEmpty ? parts[0] : parts[0] + "到" + parts[1]
        }
        let arrow = isRoundTrip ? "⇄" : "→"
        for separator in ["到", "至", "去"] {
            guard let range = text.range(of: separator) else { continue }
            var start = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            for mode in travelModes where start.hasPrefix(mode) {
                start = String(start.dropFirst(mode.count)).trimmingCharacters(in: .whitespaces)
                if start.hasPrefix("从") { start = String(start.dropFirst()).trimmingCharacters(in: .whitespaces) }
                break
            }
            let end = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !start.isEmpty, !end.isEmpty else { return nil }
            return "\(canonicalName(start)) \(arrow) \(canonicalName(end))"
        }
        return nil
    }

    // MARK: - Canonical spellings

    /// Lookup keys are lowercase with spaces, hyphens and apostrophes removed.
    private static let knownNames: [String: String] = [
        "boonlay": "Boon Lay", "lakeside": "Lakeside", "jurongeast": "Jurong East",
        "jurongwest": "Jurong West", "pioneer": "Pioneer", "jookoon": "Joo Koon",
        "chinesegarden": "Chinese Garden", "clementi": "Clementi", "buonavista": "Buona Vista", "orchard": "Orchard", "cityhall": "City Hall",
        "rafflesplace": "Raffles Place", "dhobyghaut": "Dhoby Ghaut", "bugis": "Bugis",
        "harbourfront": "HarbourFront", "changiairport": "Changi Airport", "ntu": "NTU", "nus": "NUS",
        "7eleven": "7-Eleven", "711": "7-Eleven", "seveneleven": "7-Eleven",
        "fairprice": "FairPrice", "ntucfairprice": "FairPrice", "shengsiong": "Sheng Siong",
        "coldstorage": "Cold Storage", "giant": "Giant", "starbucks": "Starbucks",
        "mcdonalds": "McDonald's", "kfc": "KFC", "subway": "Subway", "uniqlo": "Uniqlo",
        "daiso": "Daiso", "watsons": "Watsons", "guardian": "Guardian", "grab": "Grab"
    ]

    /// Brands that may lead a title when the model forgot the merchant field.
    private static let leadingBrands = [
        "麦当劳", "肯德基", "星巴克", "汉堡王", "赛百味", "必胜客", "喜茶", "瑞幸", "蜜雪冰城",
        "7-Eleven", "7-11", "FairPrice", "McDonald's", "McDonalds", "KFC", "Starbucks"
    ]

    private static func key(_ value: String) -> String {
        value.lowercased().filter { !" -'’".contains($0) }
    }

    private static func canonicalName(_ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespaces)
        if let known = knownNames[key(text)] { return known }
        // An all-lowercase Latin place name gets simple title case; mixed case,
        // digits and Chinese are kept exactly as written.
        guard !text.isEmpty, text.allSatisfy({ ($0.isASCII && $0.isLowercase) || $0 == " " }) else { return text }
        return text.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Normalizes known Latin names inside a mixed title, e.g. "boonlay" → "Boon Lay".
    private static func canonicalWords(in value: String) -> String {
        var result = value
        let pattern = "[A-Za-z0-9][A-Za-z0-9'’ -]*[A-Za-z0-9]|[A-Za-z]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let matches = regex.matches(in: value, range: NSRange(value.startIndex..., in: value))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            if let known = knownNames[key(String(result[range]))] { result.replaceSubrange(range, with: known) }
        }
        return result
    }

    private static func leadingKnownBrand(in title: String) -> (String, String)? {
        for brand in leadingBrands {
            if let rest = removingPrefix(brand, from: title) { return (canonicalName(brand), rest) }
        }
        return nil
    }

    /// Removes `prefix` (case-insensitively, plus a following "的") when real content remains.
    private static func removingPrefix(_ prefix: String, from title: String) -> String? {
        guard !prefix.isEmpty,
              let range = title.range(of: prefix, options: [.caseInsensitive, .anchored]) else { return nil }
        var rest = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("的") { rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return rest.isEmpty ? nil : rest
    }

    private static func collapse(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
