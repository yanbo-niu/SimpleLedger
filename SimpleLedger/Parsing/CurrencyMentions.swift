import Foundation

/// 3.0 (PROPOSAL 3.5 / 3.14, 用户 2026-11-21): finds currency words and symbols
/// in text. Every name comes from `CurrencyTable`; nothing here lists a
/// currency by itself.
/// - Longest name first, so "新台币"／"台币" are never read as "新币" and
///   "NT$"／"S$" are never read as a bare "$".
/// - ASCII names match whole words only ("RM" does not match inside "RMB" or
///   "farm", "SGD" not inside "SGDX").
/// - A symbol shared by several currencies ("¥"、"$") is ambiguous.
nonisolated enum CurrencyMentions {
    enum Match: Equatable {
        case currency(String)
        case ambiguous(String)
    }

    /// Symbols that stand for more than one currency. "$" is in no table entry
    /// on its own but is used for several dollars, so it is always ambiguous.
    static var ambiguousSymbols: [String] {
        var counts: [String: Int] = [:]
        for currency in CurrencyTable.all { counts[currency.symbol, default: 0] += 1 }
        return (counts.filter { $0.value > 1 }.map(\.key) + ["$", "＄", "￥"]).sorted { $0.count > $1.count }
    }

    /// Every name with its currency, longest first.
    private static var names: [(text: String, code: String)] {
        CurrencyTable.all.flatMap { currency in currency.aiNames.map { (text: $0, code: currency.code) } }
            .sorted { $0.text.count != $1.text.count ? $0.text.count > $1.text.count : $0.text < $1.text }
    }

    /// What a single piece of text names: one currency, an ambiguous symbol, or
    /// nothing. A text naming two different currencies is ambiguous.
    static func classify(_ text: String) -> Match? {
        let found = scan(text)
        let codes = Set(found.compactMap { if case let .currency(code) = $0 { code } else { nil } })
        if codes.count == 1, !found.contains(where: { if case .ambiguous = $0 { true } else { false } }) {
            return .currency(codes.first!)
        }
        if codes.count > 1 { return .ambiguous(text) }
        return found.first { if case .ambiguous = $0 { true } else { false } }
    }

    /// All mentions in reading order, each character used at most once.
    static func scan(_ text: String) -> [Match] {
        let characters = Array(text)
        var used = Array(repeating: false, count: characters.count)
        var hits: [(start: Int, match: Match)] = []
        let candidates = names.map { (Array($0.text), Match.currency($0.code)) }
            + ambiguousSymbols.map { (Array($0), Match.ambiguous($0)) }
        // Longest first across names and symbols alike.
        for (pattern, match) in candidates.sorted(by: { $0.0.count > $1.0.count }) where !pattern.isEmpty {
            var index = 0
            while index + pattern.count <= characters.count {
                let range = index..<(index + pattern.count)
                if !used[range].contains(true), matches(pattern, characters, at: index) {
                    for position in range { used[position] = true }
                    hits.append((index, match))
                    index += pattern.count
                } else {
                    index += 1
                }
            }
        }
        return hits.sorted { $0.start < $1.start }.map(\.match)
    }

    private static func matches(_ pattern: [Character], _ text: [Character], at start: Int) -> Bool {
        for (offset, character) in pattern.enumerated() {
            guard text[start + offset].lowercased() == character.lowercased() else { return false }
        }
        // Whole words for Latin names: no ASCII letter right before or after.
        guard pattern.contains(where: { $0.isASCII && $0.isLetter }) else { return true }
        let before = start > 0 ? text[start - 1] : nil
        let after = start + pattern.count < text.count ? text[start + pattern.count] : nil
        let isWordLetter: (Character?) -> Bool = { $0.map { $0.isASCII && $0.isLetter } ?? false }
        return !isWordLetter(before) && !isWordLetter(after)
    }
}
