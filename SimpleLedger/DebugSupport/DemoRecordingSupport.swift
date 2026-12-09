#if DEBUG
import Foundation
import SwiftData

/// Demo video (2026-12-09, 用户要求): only for `scripts/record_demo.sh` and
/// `DemoRecordingTests`. Needs `-stage-demo-recording` together with the
/// isolated Stage14 UUID store, so it never reads or writes the user's data,
/// and it is absent from release builds. Provides:
/// - realistic English sample accounts and two weeks of records;
/// - a transcriber that replays one REAL model response captured earlier by
///   `DemoAICaptureTests` (no network while recording);
/// - the tap indicator (`DemoTapIndicator`).
enum DemoRecordingSupport {
    struct SeedFailure: Error {}

    static let launchArgument = "-stage-demo-recording"
    /// Environment keys set by the UI test.
    static let captureEnvironmentKey = "DEMO_AI_CAPTURE_BASE64"
    static let delayEnvironmentKey = "DEMO_AI_DELAY_SECONDS"

    static var isEnabled: Bool {
        let process = ProcessInfo.processInfo
        return process.arguments.contains(launchArgument)
            && process.arguments.contains("-stage14-account-test")
            && process.environment["STAGE14_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil
    }

    // MARK: Sample data

    /// Seeds the isolated demo store once.
    @MainActor
    static func seed(in container: ModelContainer) throws {
        guard isEnabled,
              let url = container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url,
              url.path.contains("Stage14UITests"),
              try ModelContext(container).fetchCount(FetchDescriptor<SGDAccount>()) == 0 else { return }
        try seedSampleData(in: container)
    }

    /// The demo accounts and records. Also used by `DemoAICaptureTests`
    /// (in-memory store) so the captured request sees the same accounts.
    @MainActor
    static func seedSampleData(in container: ModelContainer, includeRecords: Bool = true) throws {
        let cash = try account("Cash", .cash, ["SGD": "120"], in: container)
        let dbs = try account("DBS Debit", .bank, ["SGD": "2600", "JPY": "12000"], in: container)
        let ezlink = try account("EZ-Link", .transportCard, ["SGD": "40"], in: container)
        guard includeRecords else { return }

        func sgd(_ group: AccountGroupSnapshot) -> UUID? { group.lines.first { $0.currency == "SGD" }?.id }
        // (days ago out of 13, description, merchant, category, amount, account, income)
        let records: [(Int, String, String, TransactionCategory, String, AccountGroupSnapshot, Bool)] = [
            (13, "Part-time TA pay", "NUS", .partTimeIncome, "850", dbs, true),
            (13, "Kopi C", "Toast Box", .drinksAndSnacks, "1.80", cash, false),
            (12, "Weekly groceries", "NTUC FairPrice", .groceries, "37.65", dbs, false),
            (11, "Grab to Changi", "Grab", .transport, "14.20", dbs, false),
            (10, "Economy rice", "Hawker centre", .meal, "4.50", cash, false),
            (9, "Netflix", "Netflix", .subscriptions, "19.98", dbs, false),
            (8, "MRT", "", .transport, "2.10", ezlink, false),
            (7, "T-shirt", "Uniqlo", .shopping, "29.90", dbs, false),
            (6, "Bubble tea", "LiHO", .drinksAndSnacks, "3.60", cash, false),
            (5, "Laksa", "Maxwell Food Centre", .meal, "6.00", cash, false),
            (4, "Movie", "Golden Village", .entertainment, "13.50", dbs, false),
            (3, "Bus", "", .transport, "1.19", ezlink, false),
            (2, "Hawker dinner", "Lau Pa Sat", .meal, "7.80", cash, false),
            (1, "Vitamins", "Guardian", .healthcare, "18.90", dbs, false),
            (1, "Bus", "", .transport, "1.45", ezlink, false),
            (0, "Kaya toast set", "Ya Kun", .meal, "5.20", cash, false),
        ]
        for (daysAgo, description, merchant, category, amount, group, income) in records {
            var draft = ManualTransactionDraft()
            draft.type = income ? .personalIncome : .personalExpense
            draft.category = category
            draft.amountText = amount
            draft.currency = "SGD"
            draft.description = description
            draft.merchantOrLocation = merchant
            draft.date = spreadDate(daysAgo)
            if let line = sgd(group) { draft.accountSelection = .account(line) }
            _ = try ManualTransactionSaver().save(draft, in: container)
        }
    }

    /// Spreads "N of 13 days ago" over the days of this month so far, so the
    /// ledger's Month view always shows every record (on the 9th: 0…8 days ago).
    static func spreadDate(_ daysAgo: Int, now: Date = .now) -> Date {
        let calendar = LedgerTransaction.transactionCalendar
        let today = calendar.startOfDay(for: now)
        let elapsed = calendar.component(.day, from: today) - 1
        let offset = elapsed >= 13 ? daysAgo : Int((Double(daysAgo) * Double(elapsed) / 13).rounded())
        return calendar.date(byAdding: .day, value: -offset, to: today) ?? today
    }

    @MainActor
    private static func account(_ name: String, _ type: SGDAccountType, _ balances: [String: String],
                                in container: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: "SGD")
        draft.name = name
        try draft.setType(type)
        for code in balances.keys.sorted() where code != "SGD" { draft.addLine(code) }
        for line in draft.lines { draft.setBalanceText(balances[line.currency] ?? "0", for: line.id) }
        guard let id = try AccountSaver().save(draft, in: container),
              let group = try AccountStore.groups(in: container).first(where: { $0.id == id }) else {
            throw SeedFailure()
        }
        return group
    }

    // MARK: Replayed AI response

    /// What `DemoAICaptureTests` saved: the provider's raw HTTP response body
    /// plus what is needed to replay it against freshly seeded accounts.
    struct Capture: Codable {
        struct Account: Codable {
            let id: UUID
            let name: String
        }
        let provider: String
        let model: String
        let capturedAt: Date
        let text: String
        /// The memo's day when captured (yyyy-MM-dd, Singapore).
        let sourceDay: String
        let accounts: [Account]
        let responseBody: String
    }

    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = ParsingContract.calendar
        formatter.timeZone = ParsingContract.calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Replays the captured response through the app's normal decoding and
    /// checks. Only the account IDs (new each run) and the day (moved to the
    /// recording day) are swapped; everything else is the model's own output.
    static func makeTranscriber() -> RawEntryTranscriber? {
        let process = ProcessInfo.processInfo
        guard isEnabled,
              let base64 = process.environment[captureEnvironmentKey],
              let data = Data(base64Encoded: base64) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let capture = try? decoder.decode(Capture.self, from: data),
              let provider = AIProvider(rawValue: capture.provider) else { return nil }
        let delay = Double(process.environment[delayEnvironmentKey] ?? "") ?? 2

        return RawEntryTranscriber(parse: { source, accounts, _ in
            try await Task.sleep(for: .seconds(max(0, min(delay, 30))))
            var body = capture.responseBody
            for old in capture.accounts {
                guard let new = accounts.first(where: { $0.name == old.name }) else { continue }
                for spelling in [old.id.uuidString, old.id.uuidString.lowercased()] {
                    body = body.replacingOccurrences(of: spelling, with: new.id.uuidString)
                }
            }
            body = body.replacingOccurrences(of: capture.sourceDay, with: dayString(source.createdAt))
            return try AITransactionParser.decodeContent(Data(body.utf8), provider: provider,
                                                         source: source, accounts: accounts)
            // The model ID only has to pass the saved provider's format check;
            // the replay never sends a request.
        }, modelID: { AIProvider.saved().defaultModel })
    }
}
#endif
