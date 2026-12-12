import Foundation

/// 3.1：从剪贴板文字里读出「其他 AI」给的 CSV。宽容地读：去掉代码块标记、
/// CSV 前后的说明文字和空行；列名不分大小写、顺序不限，只要有 source_id、type、
/// amount 三列，其余列可以没有。读不出来就返回 nil（整段不是简记要的格式）。
/// 这里只读文字，不判断账户、币种、原文是否存在；那些在 `OtherAIImport` 里做。
enum OtherAICSVReader {
    struct Row: Equatable {
        /// The note id cell as written (e.g. "N3F9A2C"), trimmed.
        let sourceID: String
        let cells: [OtherAICSVColumn: String]

        func value(_ column: OtherAICSVColumn) -> String? {
            let text = cells[column]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
    }

    static func read(_ text: String) -> [Row]? {
        guard !text.contains(OtherAIPrompt.marker) else { return nil }
        // Code fences and blank lines are never CSV content outside quotes.
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        guard let start = lines.firstIndex(where: { headerColumns($0) != nil }),
              let columns = headerColumns(lines[start]) else { return nil }
        let body = lines[(start + 1)...].joined(separator: "\n")
        guard let table = try? LedgerCSVFormat.rows(Data(body.utf8)) else { return nil }
        var rows: [Row] = []
        for cells in table {
            let filled = cells.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            // Blank lines and a line of prose after the CSV are not rows.
            guard filled.count >= 2 else { continue }
            guard cells.count <= columns.count else { return nil }
            var values: [OtherAICSVColumn: String] = [:]
            for (index, column) in columns.enumerated() where index < cells.count {
                if let column { values[column] = cells[index] }
            }
            let id = values[.sourceID]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // A sentence with a comma in it, not a row: no id and no amount.
            if OtherAINoteID.code(in: id) == nil, values[.amount].map({ LenientCandidateJSON.cleanMoney($0) == nil }) ?? true {
                continue
            }
            rows.append(Row(sourceID: id, cells: values))
        }
        return rows.isEmpty ? nil : rows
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
