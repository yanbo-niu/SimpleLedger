import CryptoKit
import Foundation

/// 3.1「其他 AI」：用户把提示词交给自己的 AI，AI 回一段 CSV，App 读回来放进待确认。
/// 这里是这段 CSV 的唯一定义：列名、类型取值、原文编号。提示词（`OtherAIPrompt`）
/// 和读取（`OtherAICSVReader`）都从这里读。这不是 3.0 的 29 列导出格式，那个只给
/// 「从文件导入」用，互不影响。
nonisolated enum OtherAICSVColumn: String, CaseIterable {
    case sourceID = "source_id"
    case type
    case amount
    case currency
    case category
    case account
    case toAccount = "to_account"
    case toAmount = "to_amount"
    case toCurrency = "to_currency"
    case date
    case content
    case merchant
    case note

    /// Columns a pasted CSV must have; the rest may be missing and are filled
    /// with defaults (note day, note location currency, 未指定).
    static let required: [Self] = [.sourceID, .type, .amount]

    static var header: String { allCases.map(\.rawValue).joined(separator: ",") }
}

/// The `type` column. Stored nowhere: mapped to `TransactionType` on reading.
enum OtherAIRowType: String, CaseIterable {
    case expense, income, transfer
    /// 资金往来 out (paying for someone else, lending) and in (being paid back).
    case fundOut = "fund_out"
    case fundIn = "fund_in"

    var transactionType: TransactionType {
        switch self {
        case .expense: .personalExpense
        case .income: .personalIncome
        case .transfer: .internalTransfer
        case .fundOut, .fundIn: .nonPersonalPayment
        }
    }

    /// Also accepts the app's own Chinese words, in case the AI writes them.
    init?(cell: String) {
        let text = cell.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Self(rawValue: text.lowercased().replacingOccurrences(of: "-", with: "_")) {
            self = value
            return
        }
        switch text {
        case "支出": self = .expense
        case "收入": self = .income
        case "兑换", "转账", "兑换／转账", "兑换/转账", "兑换 / 转账": self = .transfer
        default: return nil
        }
    }
}

/// A short, stable id for a note in the prompt: "N" plus the start of its UUID.
/// Derived from the note itself, so a CSV pasted any time later (even from
/// Settings) still finds its note; no mapping is stored.
/// 3.8: the prompt adds "-" and a 4-character check of the text ("N3F9A2C-1B4E"),
/// so an answer to a text that was edited since is recognised.
nonisolated enum OtherAINoteID {
    static let minimumLength = 6

    private static func hex(_ id: UUID) -> String {
        id.uuidString.replacingOccurrences(of: "-", with: "").uppercased()
    }

    /// The shortest prefix (at least 6 characters) no other note shares.
    static func make(for id: UUID, among all: [UUID]) -> String {
        let mine = hex(id)
        let others = all.filter { $0 != id }.map(hex)
        var length = minimumLength
        while length < mine.count, others.contains(where: { $0.hasPrefix(mine.prefix(length)) }) { length += 1 }
        return "N" + mine.prefix(length)
    }

    /// The id written in the prompt: `make` plus the check of the note's text.
    static func make(for id: UUID, text: String, among all: [UUID]) -> String {
        make(for: id, among: all) + "-" + textCheck(for: text)
    }

    static func textCheck(for text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(2).map { String(format: "%02X", $0) }.joined()
    }

    /// The check in a cell's id; nil when the id has none.
    static func textCheck(in cell: String) -> String? { parts(cell)?.check }

    /// The hex part of a cell that looks like one of these ids, or nil.
    static func code(in cell: String) -> String? { parts(cell)?.code }

    private static func parts(_ cell: String) -> (code: String, check: String?)? {
        var text = cell.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "[]")))
            .uppercased()
        if text.hasPrefix("N") { text.removeFirst() }
        var check: String?
        if let dash = text.firstIndex(of: "-") {
            let tail = String(text[text.index(after: dash)...])
            guard !tail.isEmpty, tail.allSatisfy(\.isHexDigit) else { return nil }
            check = tail
            text = String(text[..<dash])
        }
        guard text.count >= minimumLength, text.count <= 32, text.allSatisfy(\.isHexDigit) else { return nil }
        return (text, check)
    }

    /// The one note whose id starts with the code; nil if none or several.
    static func resolve(_ code: String, among all: [UUID]) -> UUID? {
        let found = all.filter { hex($0).hasPrefix(code) }
        return found.count == 1 ? found[0] : nil
    }
}
