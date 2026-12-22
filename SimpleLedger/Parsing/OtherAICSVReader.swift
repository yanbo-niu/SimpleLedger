import Foundation

/// 3.1：从剪贴板文字里读出「其他 AI」给的 CSV。宽容地读：去掉代码块标记、
/// CSV 前后的说明文字和空行；列名不分大小写、顺序不限，只要有 source_id、type、
/// amount 三列，其余列可以没有。读不出来就返回 nil（整段不是简记要的格式）。
/// 3.6：一行写坏了（多了逗号、引号没配对）只影响这一行：记下是第几行、为什么，其他行照读。
/// 这里只读文字，不判断账户、币种、原文是否存在；那些在 `OtherAIImport` 里做。
enum OtherAICSVReader {
    struct Row: Equatable {
        /// The note id cell as written (e.g. "N3F9A2C"), trimmed.
        let sourceID: String
        let cells: [OtherAICSVColumn: String]
        /// Position among the data rows, starting at 1 (the header is not counted).
        var number = 0
        /// Why the cells cannot be trusted; such a row is reported, never added.
        var defect: Defect?

        func value(_ column: OtherAICSVColumn) -> String? {
            let text = cells[column]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
    }

    enum Defect: Equatable {
        /// More cells than the header: usually an unquoted comma in a cell.
        case extraCells
        /// A quotation mark that is never closed.
        case brokenQuote
    }

    static func read(_ text: String) -> [Row]? {
        guard !text.contains(OtherAIPrompt.marker) else { return nil }
        // Code fences and blank lines are never CSV content outside quotes.
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        guard let start = lines.firstIndex(where: { headerColumns($0) != nil }),
              let columns = headerColumns(lines[start]) else { return nil }
        let idColumn = columns.firstIndex(of: .sourceID) ?? 0
        var rows: [Row] = []
        for (cells, isBroken) in records(Array(lines[(start + 1)...]), idColumn: idColumn) {
            let filled = cells.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            // Blank lines and a line of prose after the CSV are not rows.
            guard filled.count >= 2 else { continue }
            let extra = cells.dropFirst(columns.count).contains {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }
            var values: [OtherAICSVColumn: String] = [:]
            for (index, column) in columns.enumerated() where index < cells.count {
                if let column { values[column] = cells[index] }
            }
            let id = values[.sourceID]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // A sentence with a comma in it, not a row: no id and no amount.
            if OtherAINoteID.code(in: id) == nil, values[.amount].map({ LenientCandidateJSON.cleanMoney($0) == nil }) ?? true {
                continue
            }
            rows.append(Row(sourceID: id, cells: values, number: rows.count + 1,
                            defect: isBroken ? .brokenQuote : (extra ? .extraCells : nil)))
        }
        return rows.isEmpty ? nil : rows
    }

    /// One record per element. A quoted cell may run over several lines; when
    /// its quote never closes before the next note's row (or the end), only
    /// that line is broken and reading continues with the next one.
    private static func records(_ lines: [String], idColumn: Int) -> [(cells: [String], isBroken: Bool)] {
        func plainCells(_ line: String) -> [String] {
            line.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
        }
        func startsARow(_ line: String) -> Bool {
            let cells = plainCells(line)
            return idColumn < cells.count && cells.count > 1 && OtherAINoteID.code(in: cells[idColumn]) != nil
        }
        var result: [(cells: [String], isBroken: Bool)] = []
        var index = 0
        while index < lines.count {
            var text = lines[index]
            var end = index
            var cells = try? LedgerCSVFormat.rows(Data(text.utf8))
            while cells == nil, end + 1 < lines.count, !startsARow(lines[end + 1]) {
                end += 1
                text += "\n" + lines[end]
                cells = try? LedgerCSVFormat.rows(Data(text.utf8))
            }
            if let cells {
                result += cells.map { ($0, false) }
                index = end + 1
            } else {
                result.append((plainCells(lines[index]), true))
                index += 1
            }
        }
        return result
    }

    /// The columns of a header line (nil for unknown extra columns), or nil
    /// when the line is not a header with the required columns.
    private static func headerColumns(_ line: String) -> [OtherAICSVColumn?]? {
        let names = line.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"`")))
                .lowercased().replacingOccurrences(of: " ", with: "_")
        }
        let columns = names.map { OtherAICSVColumn(rawValue: $0) }
        guard OtherAICSVColumn.required.allSatisfy(columns.contains) else { return nil }
        return columns
    }
}
