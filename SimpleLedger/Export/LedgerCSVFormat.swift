import Foundation

/// 3.0: the one definition of the CSV columns, shared by export and import
/// (stage 6) and described for people in
/// `Design/UI-3.0-MultiCurrency/CSV_FORMAT_3.0.md`. Changing a column means
/// changing it here, in that document and in the format test together.
enum LedgerCSVColumn: String, CaseIterable {
    case date = "日期"
    case kind = "类型"
    case purpose = "资金往来用途"
    case category = "分类"
    case description = "内容"
    case actual = "实际个人收支"
    case currency = "币种"
    case location = "所在地"
    case payment = "支付方式"
    case account1 = "账户1"
    case account1Currency = "账户1币种"
    case account1Change = "账户1变化"
    case account2 = "账户2"
    case account2Currency = "账户2币种"
    case account2Change = "账户2变化"
    case charge = "实际扣款"
    case chargeCurrency = "实际扣款币种"
    case awaiting = "待补充状态"
    case fromAccount = "从账户"
    case fromAmount = "从金额"
    case fromCurrency = "从币种"
    case toAccount = "到账户"
    case toAmount = "到金额"
    case toCurrency = "到币种"
    case merchant = "商家/地点"
    case notes = "备注"
    case settlement = "结清状态"
    case createdAt = "记录时间"
    case modifiedAt = "最后修改时间"

    /// Plain-language meaning, for the format document and the import page's
    /// AI prompt.
    var meaning: String {
        switch self {
        case .date: "交易日期，yyyy-MM-dd，新加坡时间。"
        case .kind: "支出、收入或资金往来。"
        case .purpose: "资金往来时写用途：兑换／转账、代付或非个人收付、余额调整；收支留空。"
        case .category: "支出或收入的分类名，资金往来留空。"
        case .description: "交易内容（标题）。"
        case .actual: "实际个人收支，按“币种”列的币种：支出为负、收入为正、资金往来为 0。"
        case .currency: "这笔记录的币种代码：\(CurrencyTable.all.map(\.code).joined(separator: "、"))。"
        case .location: "记录时的所在地：\(LocationTable.all.map(\.name).joined(separator: "、"))。"
        case .payment: "账户名、未指定账户，或以前的人民币支付。"
        case .account1, .account2: "这笔记录动到的账户名，没有留空。"
        case .account1Currency, .account2Currency: "该账户这一行的币种代码。"
        case .account1Change, .account2Change: "该账户余额的变化，按该账户币种，增加为正、减少为负。"
        case .charge: "外币刷银行卡时的实际扣款（按卡的主币种，正数）；还没补填时留空。"
        case .chargeCurrency: "实际扣款的币种代码（卡的主币种）。"
        case .awaiting: "外币刷卡或兑换还差一端金额时写“待补充”，补齐后写“已补充”，其他留空。"
        case .fromAccount, .toAccount: "兑换／转账的转出、转入账户名；其他记录留空。"
        case .fromAmount, .toAmount: "兑换／转账转出、转入的金额（正数）；待补充的一端留空。"
        case .fromCurrency, .toCurrency: "兑换／转账转出、转入那一端的币种代码。"
        case .merchant: "商家或地点。"
        case .notes: "备注。"
        case .settlement: "以前的结清状态：未结清、部分结清、已结清，多数留空。"
        case .createdAt: "记录创建时间，yyyy-MM-dd HH:mm。"
        case .modifiedAt: "最后修改时间，yyyy-MM-dd HH:mm。"
        }
    }
}

enum LedgerCSVFormat {
    /// Written in the format document; the import page checks it (stage 6).
    static let version = "3.0"

    static var headers: [String] { LedgerCSVColumn.allCases.map(\.rawValue) }

    /// Splits CSV text into rows of fields (RFC 4180 quoting: commas, quotes
    /// and line breaks may appear inside quoted fields). A leading BOM is
    /// ignored; a final line break does not add an empty row.
    static func rows(_ data: Data) throws -> [[String]] {
        var text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if quoted {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
            } else {
                switch character {
                case "\"" where field.isEmpty: quoted = true
                case ",":
                    row.append(field)
                    field = ""
                case "\r\n", "\n", "\r":
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                default: field.append(character)
                }
            }
            index = text.index(after: index)
        }
        guard !quoted else { throw LedgerCSVFormatError.unterminatedQuote }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

enum LedgerCSVFormatError: Error, Equatable {
    case unterminatedQuote
}
