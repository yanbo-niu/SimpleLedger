import Foundation
import SwiftData

/// 3.1「其他 AI」：把读出来的 CSV 行按原文分组，存成待确认候选，和 App 内 AI
/// 转录的结果完全一样（同一套校验、同一种「还差 N 项」）。不生成正式交易，
/// 余额要等用户在待确认里确认后才变。用户 2026-12-12 确认的规则：
/// - 至少有一行的原文从「未转录」移到「待确认」（原文已转录）；
/// - 编号找不到、或原文已不在未转录（待确认、已入账、正在转录、已删除）的行跳过；
/// - 币种不在币种表里的原文整条不加入，留在未转录（3.0 规则：绝不默认成别的币种）；
/// - 账户、分类对不上：先记为未指定／其他，并提醒核对；日期读不出来：用原文保存日并提醒；
/// - 复制提示词之后改过文字的原文整条不加入，留在未转录，请用户重新复制（3.8）；
/// - 有一行写坏了的原文整条不加入，留在未转录，并说明第几行、为什么；其他原文照收（3.6）；
/// - 一次粘贴要么全部存进去，要么一笔都不存。
@MainActor
enum OtherAIImport {
    struct Result: Equatable {
        /// Candidate rows added to 待确认.
        var addedRows = 0
        /// Notes moved from 未转录 to 待确认.
        var transcribedNotes = 0
        /// Rows whose note was unknown or no longer untranscribed.
        var skippedRows = 0
        /// Notes not added because they use a currency outside the table.
        var unsupportedCurrencyNotes = 0
        /// Notes not added because their rows could not be read.
        var unreadableNotes = 0
        /// 3.8: notes not added because their text was edited after the prompt was copied.
        var editedNotes = 0
        /// 3.6: which rows were at fault, in paste order.
        var problems: [Problem] = []
    }

    /// One row that kept its note (or itself) out, for the user to look at.
    struct Problem: Equatable {
        enum Reason: Equatable { case extraCells, brokenQuote, unsupportedCurrency, unreadable, noteEdited }
        let row: Int
        /// The start of the note's text; nil when the row names no known note.
        let note: String?
        let reason: Reason
    }

    enum Outcome: Equatable {
        /// Not a CSV this app asked for; nothing changed.
        case invalid
        /// A readable CSV; `addedRows` may be 0 when every row was skipped.
        case done(Result)
    }

    static func run(_ text: String, in container: ModelContainer, now: Date = .now,
                    persist: (ModelContext) throws -> Void = { try $0.save() }) throws -> Outcome {
        guard let rows = OtherAICSVReader.read(text) else { return .invalid }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let entries = try context.fetch(FetchDescriptor<RawEntry>())
        let allIDs = entries.map(\.id)
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = try AccountStore.groups(in: container)
        let accounts = groups.map(ParsingAccount.init)

        var result = Result()
        var order: [UUID] = []
        var rowsByNote: [UUID: [OtherAICSVReader.Row]] = [:]
        for row in rows {
            guard let code = OtherAINoteID.code(in: row.sourceID),
                  let id = OtherAINoteID.resolve(code, among: allIDs) else {
                if let defect = row.defect {
                    result.problems.append(Problem(row: row.number, note: nil, reason: reason(defect)))
                }
                result.skippedRows += 1
                continue
            }
            if rowsByNote[id] == nil { order.append(id) }
            rowsByNote[id, default: []].append(row)
        }

        let links = LinkedNotes.replies(in: container)
        var prepared: [([RawEntry], ParsedCandidateGroup)] = []
        for id in order {
            let noteRows = rowsByNote[id] ?? []
            guard let entry = byID[id], try isUntranscribed(entry, in: context) else {
                result.skippedRows += noteRows.count
                continue
            }
            // 3.15: with its replies, as the prompt had it.
            let thread = try LinkedNotes.thread(of: id, replies: links, in: context)
            let source = RawEntrySourceSnapshot(thread: thread.map { RawEntrySourceSnapshot($0) }, replies: links)
            // The answer describes the old text; an id without a check (copied
            // before 3.8, or shortened by the AI) cannot be compared.
            if let old = noteRows.first(where: { row in
                OtherAINoteID.textCheck(in: row.sourceID).map { $0 != OtherAINoteID.textCheck(for: source.originalText) } ?? (thread.count > 1)
            }) ?? (source.id == id ? nil : noteRows.first) {
                result.editedNotes += 1
                result.problems.append(Problem(row: old.number, note: excerpt(entry), reason: .noteEdited))
                continue
            }
            // Adding only the readable rows would mark the note done and lose the rest.
            if let bad = noteRows.first(where: { $0.defect != nil }), let defect = bad.defect {
                result.unreadableNotes += 1
                result.problems.append(Problem(row: bad.number, note: excerpt(entry), reason: reason(defect)))
                continue
            }
            do {
                let parsed = try group(noteRows, source: source, groups: groups, accounts: accounts)
                prepared.append((thread, try PendingCandidateSafety.validate(parsed, source: source, accounts: accounts)
                    .kept(for: RawEntrySourceSnapshot(entry))))
            } catch ParsingError.unsupportedCurrency {
                result.unsupportedCurrencyNotes += 1
                let bad = noteRows.first { (try? candidate($0, source: source, groups: groups)) == nil }
                result.problems.append(Problem(row: (bad ?? noteRows[0]).number, note: excerpt(entry),
                                               reason: .unsupportedCurrency))
            } catch {
                result.unreadableNotes += 1
                let bad = noteRows.first {
                    (try? group([$0], source: source, groups: groups, accounts: accounts)) == nil
                }
                result.problems.append(Problem(row: (bad ?? noteRows[0]).number, note: excerpt(entry),
                                               reason: .unreadable))
            }
        }
        result.problems.sort { $0.row < $1.row }

        guard !prepared.isEmpty else { return .done(result) }
        do {
            for (thread, safe) in prepared {
                let entry = thread[0]
                context.insert(PendingCandidateGroup(parsed: safe, createdAt: now))
                for (position, candidate) in safe.candidates.enumerated() {
                    context.insert(PendingTransactionCandidate(parsed: candidate, groupID: safe.id,
                                                              sourceRawEntryID: entry.id, position: position))
                }
                entry.status = .needsReview
                entry.errorMessage = nil
                entry.updatedAt = now
                result.addedRows += safe.candidates.count
                LinkedNotes.insertFollowers(thread.dropFirst(), of: entry.id, now: now, in: context)
                result.transcribedNotes += thread.count
            }
            try persist(context)
        } catch {
            context.rollback()
            throw TranscriptionError.persistenceFailed
        }
        return .done(result)
    }

    private static func reason(_ defect: OtherAICSVReader.Defect) -> Problem.Reason {
        switch defect {
        case .extraCells: .extraCells
        case .brokenQuote: .brokenQuote
        }
    }

    private static func excerpt(_ entry: RawEntry) -> String {
        let line = entry.originalText.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > 16 ? line.prefix(16) + "…" : line
    }

    /// Same conditions as 按原文自己填, 修改原文 and a new transcription: still in 未转录,
    /// not being transcribed, and nothing (group, candidate, posting) attached.
    static func isUntranscribed(_ entry: RawEntry, in context: ModelContext) throws -> Bool {
        guard entry.status == .notTranscribed || entry.status == .failed,
              entry.transcriptionAttemptID == nil, entry.linkedTransactionIDs.isEmpty else { return false }
        let sourceID = entry.id
        let groups = FetchDescriptor<PendingCandidateGroup>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        let candidates = FetchDescriptor<PendingTransactionCandidate>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        let postings = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.sourceRawEntryID == sourceID })
        return try context.fetchCount(groups) == 0 && context.fetchCount(candidates) == 0
            && context.fetchCount(postings) == 0
    }

    // MARK: Rows → the AI response shape

    /// Builds the same JSON a live AI response has and runs the same validator,
    /// so every rule (currency decision, 其他 for a missing category, transfer
    /// ends, 资金往来 without an account) is the in-app one.
    static func group(_ rows: [OtherAICSVReader.Row], source: RawEntrySourceSnapshot,
                      groups: [AccountGroupSnapshot], accounts: [ParsingAccount]) throws -> ParsedCandidateGroup {
        let candidates = try rows.map { try candidate($0, source: source, groups: groups) }
        let data = try JSONSerialization.data(withJSONObject: ["candidates": candidates, "ambiguities": [String]()])
        return try ParsingCandidateValidator.decode(data, source: source, accounts: accounts, requiresCurrency: true)
    }

    private static func candidate(_ row: OtherAICSVReader.Row, source: RawEntrySourceSnapshot,
                                  groups: [AccountGroupSnapshot]) throws -> [String: Any] {
        var doubts: [String] = []
        let kind = row.value(.type).flatMap(OtherAIRowType.init(cell:))
        let amount = row.value(.amount).flatMap(LenientCandidateJSON.cleanMoney).map(unsigned)

        func account(_ column: OtherAICSVColumn) -> UUID? {
            guard let name = row.value(column) else { return nil }
            let found = groups.filter {
                $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame
            }
            if found.count == 1 { return found[0].id }
            if kind != .transfer { doubts.append(CandidateIssueText.otherAIAccountNotFound) }
            return nil
        }

        var value: [String: Any] = [
            "type": orNull(kind?.transactionType.rawValue),
            "category": NSNull(),
            "paymentMethod": NSNull(),
            "movements": [[String: Any]](),
            "actualAmount": NSNull(),
            "amountBasis": amount == nil ? "unknown" : "sgd",
            "toCurrency": NSNull(),
            "toCurrencyText": NSNull(),
            "unsupportedCurrencyText": NSNull(),
        ]
        let first = account(.account)
        switch kind {
        case .transfer:
            let received = row.value(.toAmount).flatMap(LenientCandidateJSON.cleanMoney).map(unsigned)
            value["actualAmount"] = "0"
            value["paymentMethod"] = PaymentMethod.sgdAccount.rawValue
            value["movements"] = [
                ["accountID": orNull(first?.uuidString), "deltaAmount": orNull(amount.map { "-" + $0 })],
                ["accountID": orNull(account(.toAccount)?.uuidString), "deltaAmount": orNull(received)],
            ]
        case .fundOut, .fundIn:
            value["actualAmount"] = "0"
            let delta = amount.map { kind == .fundOut ? "-" + $0 : $0 }
            if first != nil || delta != nil {
                value["movements"] = [["accountID": orNull(first?.uuidString), "deltaAmount": orNull(delta)]]
            }
        case .expense, .income, nil:
            let signed = amount.map { kind == .income ? $0 : "-" + $0 }
            // No direction given: the validator records an expense and asks.
            value["actualAmount"] = orNull(kind == nil ? amount : signed)
            if let first {
                value["movements"] = [["accountID": first.uuidString, "deltaAmount": orNull(signed)]]
                value["paymentMethod"] = PaymentMethod.sgdAccount.rawValue
            }
            if let name = row.value(.category) {
                if let category = category(name) { value["category"] = category.rawValue }
                else { doubts.append(CandidateIssueText.otherAICategoryNotFound) }
            }
        }

        let (stated, quoted) = try currency(row.value(.currency), source: source)
        // 3.15: an outside currency prices a purchase or income, nothing else.
        if kind == .transfer || kind == .fundOut || kind == .fundIn, OutsideCurrencyTable.contains(stated) {
            throw ParsingError.unsupportedCurrency
        }
        value["currency"] = orNull(stated)
        value["currencyText"] = orNull(quoted)
        if kind == .expense || kind == .income || kind == nil,
           let charge = actualCharge(row, stated: stated, quoted: quoted, source: source,
                                     account: groups.first { $0.id == first }), let first {
            let delta = kind == .income ? charge.amount : "-" + charge.amount
            value["movements"] = [["accountID": first.uuidString, "deltaAmount": delta]]
            value["toCurrency"] = charge.currency
            value["toCurrencyText"] = orNull(charge.quoted)
        }
        if kind == .transfer {
            let (toStated, toQuoted) = try currency(row.value(.toCurrency), source: source)
            guard !OutsideCurrencyTable.contains(toStated) else { throw ParsingError.unsupportedCurrency }
            value["toCurrency"] = orNull(toStated)
            value["toCurrencyText"] = orNull(toQuoted)
        }

        var date: String?
        if let cell = row.value(.date) {
            let day = String(cell.prefix { $0 != " " && $0 != "T" })
            date = LenientCandidateJSON.cleanDate(day).flatMap { isRealDay($0) ? $0 : nil }
            if date == nil { doubts.append(CandidateIssueText.otherAIDateUnreadable) }
        }
        value["transactionDate"] = orNull(date)

        let excerpt = LenientCandidateJSON.cut(source.originalText, 4000)
        value["description"] = row.value(.content).map { LenientCandidateJSON.cut($0, 1024) } ?? "记录"
        value["merchantOrLocation"] = orNull(row.value(.merchant).map { LenientCandidateJSON.cut($0, 512) })
        value["notes"] = orNull(row.value(.note).map { LenientCandidateJSON.cut($0, 2048) })
        value["sourceExcerpt"] = excerpt
        value["ambiguities"] = doubts
        return value
    }

    /// 3.5: both amounts in the note (8 新币, 微信 paid 41.33 元人民币): what the
    /// account was charged. Only when its currency is another one than the
    /// purchase's and the account holds it; otherwise the row is read as if
    /// to_amount were empty, so a number is never booked in the wrong currency.
    private static func actualCharge(_ row: OtherAICSVReader.Row, stated: String?, quoted: String?,
                                     source: RawEntrySourceSnapshot, account: AccountGroupSnapshot?)
        -> (amount: String, currency: String, quoted: String?)? {
        guard let account, let amount = row.value(.toAmount).flatMap(LenientCandidateJSON.cleanMoney).map(unsigned),
              let cell = row.value(.toCurrency), let (code, word) = try? currency(cell, source: source),
              let code else { return nil }
        let purchase = CandidateCurrencyDecision.decide(
            statedCurrency: stated, currencyText: quoted, originalText: source.originalText,
            account: ParsingAccount(account), location: source.locationCode).currency
        let side = CandidateCurrencyDecision.decide(
            statedCurrency: code, currencyText: word, originalText: source.originalText,
            account: nil, location: source.locationCode).currency
        guard side == code, side != purchase, account.lines.contains(where: { $0.currency == side }) else { return nil }
        return (amount, code, word)
    }

    private static func orNull(_ value: String?) -> Any { value ?? NSNull() }

    /// A plain decimal without its sign: the type gives the direction.
    private static func unsigned(_ amount: String) -> String {
        amount.hasPrefix("-") || amount.hasPrefix("+") ? String(amount.dropFirst()) : amount
    }

    /// Matches the Chinese name, its English name or the stored code.
    /// The prompt lists "正餐 (Meals)"; either half, or both, is accepted.
    private static func category(_ cell: String) -> TransactionCategory? {
        let names = [cell] + cell.split(whereSeparator: { "()（）".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return TransactionCategory.allCases.first { category in
            names.contains { name in
                LedgerCSVLanguage.matches(name, category.displayName)
                    || category.rawValue.caseInsensitiveCompare(name) == .orderedSame
            }
        }
    }

    /// The model's currency, as the in-app AI reports it: a code plus the word
    /// for it found verbatim in the note (code decides, `CandidateCurrencyDecision`).
    /// What is no currency at all fails the note, never defaulting to another.
    private static func currency(_ cell: String?, source: RawEntrySourceSnapshot) throws -> (String?, String?) {
        guard let cell else { return (nil, nil) }
        let code: String
        if CurrencyTable.currency(cell.uppercased()) != nil || OutsideCurrencyTable.contains(cell.uppercased()) {
            code = cell.uppercased()
        } else {
            switch CurrencyMentions.classify(cell) {
            case let .currency(found)?: code = found
            case .ambiguous?:
                // "$"／"¥": decided by the note's location, as in-app.
                return (nil, source.originalText.contains(cell) ? cell : nil)
            case nil: throw ParsingError.unsupportedCurrency
            }
        }
        let word = CurrencyMentions.word(for: code, in: source.originalText)
        return (code, word)
    }

    private static func isRealDay(_ text: String) -> Bool {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        let calendar = ParsingContract.calendar
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return false
        }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        return actual.year == parts[0] && actual.month == parts[1] && actual.day == parts[2]
    }
}
