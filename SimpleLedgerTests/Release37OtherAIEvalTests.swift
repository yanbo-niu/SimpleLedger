import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.7: the fixed notes in `Fixtures/other-ai-eval-3.7.json` for the「其他 AI」copy
/// prompt. The user pastes the prompt files into a real AI by hand; nothing here
/// calls an AI. Replies go through the real `OtherAICSVReader` and `OtherAIImport`,
/// and the saved candidates are scored.
///
/// Files are written only when a folder is given:
///   TEST_RUNNER_SL_OTHER_AI_OUT=/path  → normal.txt, ask.txt, one-note.txt, ask-answers.txt, 3.14.txt
/// 3.14.txt has the notes of `Fixtures/other-ai-eval-3.14.json`: money between people,
/// and purchases charged in another currency.
///
/// Scoring: a note passes only when the number and order of rows, type, amount,
/// currency, account(s), actual charge and day are all right, the title keeps the
/// note's language, and no discount word is in the note field where that is checked.
/// Category is scored on its own and never decides a pass. So are misplaced titles:
/// rows whose content cell is empty or holds a date because the AI miscounted cells.
@MainActor
struct Release37OtherAIEvalTests {
    nonisolated private static let environment = ProcessInfo.processInfo.environment
    private static let singapore = TimeZone(identifier: "Asia/Singapore")!

    struct Fixture: Decodable {
        struct Account: Decodable { let name, type, currency: String }
        let accounts: [Account]
        let normal, ask: [Case]
    }

    struct Case: Decodable {
        enum Outcome: String, Decodable { case rows, none, unsupported }
        struct Row: Decodable {
            let type, amount, currency, account: String
            let categories: [String]
            let toAccount, toAmount, toCurrency, charge, chargeCurrency, language: String?
            let dayOffset: Int?
            let noteExcludes: [String]?
            let currencyDoubt: Bool?
        }
        let id, note, text, location, savedAt: String
        let outcome: Outcome
        let rows: [Row]
        let answer: String?
        /// 3.15: said in reply to it, each to the one before.
        let replies: [String]?

        var uuid: UUID { UUID(uuidString: "\(note)00-0000-4000-8000-000000000000")! }
        var saved: Date { ISO8601DateFormatter().date(from: savedAt)! }
        var sourceID: String { "N" + note }
        func replyID(_ index: Int) -> UUID { UUID(uuidString: "0\(index + 1)\(note)-0000-4000-8000-000000000000")! }
        /// The id as the prompt writes it, with the check of the note and its replies.
        var wholeID: String {
            sourceID + "-" + OtherAINoteID.textCheck(for: ([text] + (replies ?? [])).joined(separator: "\n"))
        }
    }

    struct Score {
        var problems: [String: [String]] = [:]
        var categoryRight = 0, categoryTotal = 0
        var categoryMisses: [String] = []
        var misplacedTitles: [String] = []
        var rowCount = 0
    }

    private static func fixture(_ version: String = "3.7") throws -> Fixture {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/other-ai-eval-\(version).json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private static func store(_ fixture: Fixture, _ cases: [Case]) throws -> ModelContainer {
        // Who replies to whom stands in a file beside the database.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OtherAIEval-\(UUID())", isDirectory: true)
        let hasReplies = cases.contains { $0.replies != nil }
        if hasReplies { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let store = try StoreUpgrader.openContainer(hasReplies
            ? StoreBackupMaker.configuration(folder.appendingPathComponent("ledger.store"))
            : ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        for account in fixture.accounts {
            var draft = AccountDraft(defaultCurrency: account.currency)
            draft.name = account.name
            let type = try #require(SGDAccountType(rawValue: account.type))
            try draft.setType(type)
            if type == .bank { draft.setPrimary(account.currency) }
            draft.setBalanceText("50000", for: draft.lines[0].id)
            _ = try #require(try AccountSaver().save(draft, in: store))
        }
        let context = ModelContext(store)
        var talk = ChatTalkContent()
        for item in cases {
            let entry = RawEntry(id: item.uuid, originalText: item.text, createdAt: item.saved)
            entry.locationCodeRaw = item.location
            context.insert(entry)
            for (index, text) in (item.replies ?? []).enumerated() {
                let reply = RawEntry(id: item.replyID(index), originalText: text,
                                     createdAt: item.saved.addingTimeInterval(Double(index + 1) * 60))
                reply.locationCodeRaw = item.location
                context.insert(reply)
                talk.quotes[reply.id] = ChatQuote(noteID: index == 0 ? item.uuid : item.replyID(index - 1), text: nil)
            }
        }
        if hasReplies {
            #expect(ChatTalkStore(url: ChatTalkStore.url(beside: folder.appendingPathComponent("ledger.store"))).save(talk))
        }
        try context.save()
        return store
    }

    static func prompt(_ fixture: Fixture, _ cases: [Case]) throws -> String {
        let store = try store(fixture, cases)
        return OtherAIPrompt.text(
            notes: cases.map { item in
                let first = RawEntrySourceSnapshot(id: item.uuid, originalText: item.text, createdAt: item.saved, location: item.location)
                let replies = (item.replies ?? []).enumerated().map { index, text in
                    RawEntrySourceSnapshot(id: item.replyID(index), originalText: text,
                                           createdAt: item.saved.addingTimeInterval(Double(index + 1) * 60), location: item.location)
                }
                let thread = [first] + replies
                let links = Dictionary(uniqueKeysWithValues: zip(replies.map(\.id), thread.map(\.id)))
                return .init(RawEntrySourceSnapshot(thread: thread, replies: links))
            },
            allNoteIDs: cases.flatMap { item in [item.uuid] + (item.replies ?? []).indices.map(item.replyID) }, accounts: try AccountStore.groups(in: store))
    }

    // MARK: Scoring

    private static func cents(_ text: String?, _ currency: String = CurrencyTable.legacyCode) -> Int64? {
        text.flatMap { try? Money.parseSigned($0, currency: currency) }
    }

    static func score(_ reply: String, _ fixture: Fixture, _ cases: [Case]) throws -> Score {
        let store = try store(fixture, cases)
        let names = Dictionary(uniqueKeysWithValues: try AccountStore.groups(in: store).map { ($0.id, $0.name) })
        let outcome = try OtherAIImport.run(reply, in: store)
        var score = Score()
        guard case let .done(result) = outcome else {
            for item in cases { score.problems[item.id] = ["整份回复读不出 CSV"] }
            return score
        }
        let csvRows = OtherAICSVReader.read(reply) ?? []
        let written = Set(csvRows.map { $0.sourceID.uppercased() })
        score.rowCount = csvRows.count
        score.misplacedTitles = csvRows.filter { row in
            let title = row.value(.content) ?? ""
            return title.isEmpty || title.range(of: "^\\d{4}-\\d{2}-\\d{2}", options: .regularExpression) != nil
        }.map { "\($0.sourceID)#\($0.number)" }
        for item in cases {
            var problems: [String] = []
            let group = try PendingCandidateReader.load(sourceID: item.uuid, in: store)
            let found = group?.candidates ?? []
            switch item.outcome {
            case .none:
                if written.contains(where: { $0.hasPrefix(item.sourceID) }) { problems.append("不该有记录") }
            case .unsupported:
                let flagged = result.problems.contains {
                    $0.reason == .unsupportedCurrency && $0.note.map { item.text.hasPrefix($0.replacingOccurrences(of: "…", with: "")) } == true
                }
                if group != nil || !flagged { problems.append("应写出不支持的币种，让 App 留在未转录") }
            case .rows:
                if found.count != item.rows.count { problems.append("笔数：应 \(item.rows.count)，得 \(found.count)") }
            }
            for (index, expected) in item.rows.enumerated() {
                if !expected.categories.isEmpty { score.categoryTotal += 1 }
                guard index < found.count else { continue }
                let got = found[index]
                problems += check(got, expected, item, names).map { "第\(index + 1)笔" + $0 }
                guard !expected.categories.isEmpty else { continue }
                if let category = got.category?.rawValue, expected.categories.contains(category) { score.categoryRight += 1 }
                else { score.categoryMisses.append("\(item.id) \(got.category?.rawValue ?? "无")") }
            }
            if !problems.isEmpty { score.problems[item.id] = problems }
        }
        return score
    }

    private static func check(_ got: ParsedTransactionCandidate, _ expected: Case.Row, _ item: Case,
                              _ names: [UUID: String]) -> [String] {
        var problems: [String] = []
        let amount = cents(expected.amount, expected.currency)!
        let kind = OtherAIRowType(rawValue: expected.type)!
        let out = kind != .income && kind != .fundIn
        let signed = out ? -amount : amount
        if got.type != kind.transactionType { problems.append("类型：\(got.type?.rawValue ?? "无")") }
        if got.currency != expected.currency { problems.append("币种：\(got.currency ?? "无")") }
        let doubt = got.ambiguities.contains { CandidateIssueText.currencyDoubts.contains($0) }
        if doubt != (expected.currencyDoubt ?? false) { problems.append(doubt ? "多了币种待确认" : "没有提醒确认币种") }
        if kind == .expense || kind == .income, got.actualAmountCents != signed {
            problems.append("金额：\(got.actualAmountCents.map { Money.formatted($0) } ?? "无")")
        }
        func name(_ index: Int) -> String {
            got.movements.indices.contains(index) ? got.movements[index].accountID.flatMap { names[$0] } ?? "" : ""
        }
        if name(0) != expected.account { problems.append("账户：\(name(0).isEmpty ? "未指定" : name(0))") }
        let delta = got.movements.first?.deltaCents
        if let charge = cents(expected.charge) {
            if delta != (out ? -charge : charge) || got.secondCurrency != expected.chargeCurrency {
                problems.append("实际扣款：\(delta.map { Money.formatted($0) } ?? "无") \(got.secondCurrency ?? "")")
            }
        } else if !expected.account.isEmpty, delta != signed, !(delta == nil && got.secondCurrency != nil && kind != .transfer) {
            // No charge stated: the same amount, or left waiting in the account's own currency.
            problems.append("账户变化：\(delta.map { Money.formatted($0) } ?? "无")")
        }
        if kind == .transfer {
            if name(1) != expected.toAccount { problems.append("转入账户：\(name(1))") }
            let received = got.movements.count > 1 ? got.movements[1].deltaCents : nil
            if received != cents(expected.toAmount ?? expected.amount) { problems.append("转入金额：\(received.map { Money.formatted($0) } ?? "无")") }
            if (got.secondCurrency ?? got.currency) != (expected.toCurrency ?? expected.currency) {
                problems.append("转入币种：\(got.secondCurrency ?? "无")")
            }
        }
        let calendar = LedgerTransaction.transactionCalendar
        let day = calendar.date(byAdding: .day, value: expected.dayOffset ?? 0, to: calendar.startOfDay(for: item.saved))!
        if got.transactionDate != day || got.ambiguities.contains(CandidateIssueText.otherAIDateUnreadable) {
            problems.append("日期不对")
        }
        let title = got.transactionDescription + (got.merchantOrLocation ?? "")
        let hasHan = title.range(of: "\\p{Han}", options: .regularExpression) != nil
        if expected.language == "en", hasHan { problems.append("英文原文被译成中文") }
        if expected.language == nil, !hasHan, item.text.range(of: "[A-Za-z]{2}", options: .regularExpression) == nil {
            problems.append("中文原文被译成英文")
        }
        for word in expected.noteExcludes ?? [] where got.notes?.localizedCaseInsensitiveContains(word) == true {
            problems.append("备注写了“\(word)”")
        }
        return problems
    }

    // MARK: The standard answers themselves

    /// The approved answers written as the CSV a perfect AI would send.
    private static func perfectReply(_ cases: [Case], alwaysNameCurrency: Bool) -> String {
        func cell(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = [OtherAICSVColumn.header]
        for item in cases {
            if item.outcome == .unsupported { lines.append("\(item.sourceID),expense,80,HKD,正餐,DBS,,,,,吃饭,,") }
            for row in item.rows {
                let local = LocationTable.location(item.location)?.defaultCurrency
                let currency = row.currencyDoubt == true ? "$"
                    : (alwaysNameCurrency || row.currency != local ? row.currency : "")
                let day = LedgerTransaction.transactionCalendar.date(byAdding: .day, value: row.dayOffset ?? 0, to: item.saved)!
                let category = row.categories.first.flatMap(TransactionCategory.init(rawValue:))?.displayName ?? ""
                lines.append([item.wholeID, row.type, row.amount, currency, category, row.account, row.toAccount ?? "",
                              row.toAmount ?? row.charge ?? "", row.toCurrency ?? row.chargeCurrency ?? "",
                              row.dayOffset == nil ? "" : day.formatted(.iso8601.year().month().day().timeZone(separator: .omitted)).prefix(10).description,
                              cell(item.text), "", ""].joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n")
    }

    @Test(arguments: [false, true])
    func theStandardAnswersPassTheRealReaderAndImporter(alwaysNameCurrency: Bool) throws {
        try LedgerClock.$testZone.withValue(Self.singapore) {
            for (fixture, cases) in try [Self.fixture(), Self.fixture("3.14"), Self.fixture("3.15")].flatMap({ [($0, $0.normal), ($0, $0.ask)] })
            where !cases.isEmpty {
                let score = try Self.score(Self.perfectReply(cases, alwaysNameCurrency: alwaysNameCurrency), fixture, cases)
                #expect(score.problems.isEmpty, "\(score.problems)")
                #expect(score.categoryRight == score.categoryTotal, "\(score.categoryMisses)")
            }
        }
    }

    /// Guards the scorer: typical AI mistakes must not pass.
    @Test func theScorerCatchesWrongReplies() throws {
        try LedgerClock.$testZone.withValue(Self.singapore) {
            let fixture = try Self.fixture()
            let good = Self.perfectReply(fixture.normal, alwaysNameCurrency: false)
            let mistakes: [(from: String, to: String, note: String)] = [
                ("expense,42.60", "expense,14.20", "三个人"),
                ("fund_in,20.00", "income,20.00", "小王还我"),
                ("expense,64.00,,日常购物,OCBC", "expense,64.00,,日常购物,DBS", "买鞋"),
                ("微信,,64.80,CNY", "微信,,,", "打车花了12.5"),
                ("expense,80.00,HKD", "expense,80.00,", "在香港"),
                // A bare "$" left empty in Japan is silently booked as yen.
                ("expense,12.00,$", "expense,12.00,", "$12 snacks"),
            ]
            for mistake in mistakes {
                #expect(good.contains(mistake.from))
                let bad = good.replacingOccurrences(of: mistake.from, with: mistake.to)
                let failed = try Self.score(bad, fixture, fixture.normal).problems.keys.sorted()
                let expected = fixture.normal.filter { $0.text.hasPrefix(mistake.note) }.map(\.id)
                #expect(failed == expected, "\(mistake.note)")
            }
        }
    }

    /// One cell too few or too many moves the title out of its column.
    @Test func theScorerCountsMisplacedTitles() throws {
        try LedgerClock.$testZone.withValue(Self.singapore) {
            let fixture = try Self.fixture()
            let one = Array(fixture.normal.prefix(1))
            let id = one[0].sourceID
            for (row, misplaced) in [("5.8,,正餐,现金,,,,2026-12-07,午饭,,", 0), ("5.8,,正餐,现金,,,,,2026-12-07,午饭,", 1),
                                     ("5.8,,正餐,现金,,,,,,午饭,", 1)] {
                let score = try Self.score("\(OtherAICSVColumn.header)\n\(id),expense,\(row)", fixture, one)
                #expect(score.misplacedTitles.count == misplaced, "\(row)")
            }
        }
    }

    // MARK: Real replies brought back by the user

    /// TEST_RUNNER_SL_OTHER_AI_REPLIES=/path: every .txt there is one unedited final
    /// reply; "ask" in the file name picks the asking notes, "3.14" and "3.15" the notes of that version. Prints one report per file.
    @Test(.enabled(if: environment["SL_OTHER_AI_REPLIES"] != nil))
    func scoreReplies() throws {
        try LedgerClock.$testZone.withValue(Self.singapore) {
            let folder = URL(fileURLWithPath: try #require(Self.environment["SL_OTHER_AI_REPLIES"]))
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "txt" }.sorted { $0.path < $1.path }
            for file in files {
                let fixture = try Self.fixture(["3.15", "3.14"].first { file.lastPathComponent.contains($0) } ?? "3.7")
                let cases = file.lastPathComponent.contains("ask") ? fixture.ask : fixture.normal
                let score = try Self.score(String(contentsOf: file, encoding: .utf8), fixture, cases)
                print("REPLY \(file.lastPathComponent) 通过 \(cases.count - score.problems.count)/\(cases.count) 分类 \(score.categoryRight)/\(score.categoryTotal) \(score.categoryMisses) 标题错位 \(score.misplacedTitles.count)/\(score.rowCount) \(score.misplacedTitles.prefix(5))")
                for item in cases {
                    guard let problems = score.problems[item.id] else { continue }
                    print("REPLY   \(item.id) \(item.text)：\(problems.joined(separator: "；"))")
                }
            }
        }
    }

    // MARK: Files for the user to paste

    @Test(.enabled(if: environment["SL_OTHER_AI_OUT"] != nil))
    func writePromptFiles() throws {
        try LedgerClock.$testZone.withValue(Self.singapore) {
            let folder = URL(fileURLWithPath: try #require(Self.environment["SL_OTHER_AI_OUT"]))
            let fixture = try Self.fixture()
            try Self.prompt(fixture, fixture.normal).write(to: folder.appendingPathComponent("normal.txt"), atomically: true, encoding: .utf8)
            try Self.prompt(fixture, fixture.ask).write(to: folder.appendingPathComponent("ask.txt"), atomically: true, encoding: .utf8)
            try Self.prompt(fixture, Array(fixture.normal.prefix(1))).write(to: folder.appendingPathComponent("one-note.txt"), atomically: true, encoding: .utf8)
            let people = try Self.fixture("3.14")
            try Self.prompt(people, people.normal).write(to: folder.appendingPathComponent("3.14.txt"), atomically: true, encoding: .utf8)
            let latest = try Self.fixture("3.15")
            try Self.prompt(latest, latest.normal).write(to: folder.appendingPathComponent("3.15.txt"), atomically: true, encoding: .utf8)
            try Self.prompt(latest, latest.ask).write(to: folder.appendingPathComponent("3.15-ask.txt"), atomically: true, encoding: .utf8)
            let answers = fixture.ask.compactMap(\.answer).joined(separator: "\n") + "\n"
            try answers.write(to: folder.appendingPathComponent("ask-answers.txt"), atomically: true, encoding: .utf8)
        }
    }
}
