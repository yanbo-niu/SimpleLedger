#if DEBUG
import Foundation

/// Available only with the same explicit UUID disk-isolation switches as the UI
/// tests. It never reads a key, contacts a server, seeds data, or changes settings.
enum Stage22UITestSupport {
    static func makeTranscriber() -> RawEntryTranscriber? {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("-stage22-transcription-test"),
              process.arguments.contains("-stage14-account-test"),
              let value = process.environment["STAGE14_STORE_ID"],
              UUID(uuidString: value) != nil else { return nil }

        return RawEntryTranscriber(parse: { source, accounts, _ in
            if let seconds = Int(process.environment["STAGE22_DELAY_SECONDS"] ?? ""),
               (1...30).contains(seconds) {
                try await Task.sleep(for: .seconds(seconds))
            }
            if source.originalText.contains("Stage22 网络失败"),
               process.environment["STAGE22_NETWORK_AVAILABLE"] != "1" {
                throw ParsingError.networkUnavailable
            }

            let formatter = DateFormatter()
            formatter.calendar = ParsingContract.calendar
            formatter.timeZone = ParsingContract.calendar.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let date = formatter.string(from: source.createdAt)
            let candidates: [[String: Any]] = [
                candidate(description: "Stage22 午饭候选",
                          amount: source.originalText.contains("Stage22 缺金额") ? nil : "-5.80", category: "meal",
                          date: date, excerpt: source.originalText),
                candidate(description: "Stage22 饮料候选", amount: "-2.00", category: "drinksAndSnacks",
                          date: date, excerpt: source.originalText)
            ]
            let data = try JSONSerialization.data(withJSONObject: [
                "candidates": candidates, "ambiguities": [String]()
            ])
            return try ParsingCandidateValidator.decode(data, source: source, accounts: accounts,
                                                        requiresCurrency: true)
        }, modelID: { AIProvider.openAI.defaultModel })
    }

    private static func candidate(description: String, amount: String?, category: String,
                                  date: String, excerpt: String) -> [String: Any] {
        ["transactionDate": date, "type": "personalExpense", "category": category,
         "description": description, "actualAmount": amount ?? NSNull(), "amountBasis": amount == nil ? "unknown" : "sgd",
         "paymentMethod": NSNull(), "movements": [[String: Any]](),
         "merchantOrLocation": NSNull(), "notes": NSNull(), "sourceExcerpt": excerpt,
         // 3.0 shape: no currency said, so the memo location decides.
         "currency": NSNull(), "currencyText": NSNull(),
         "ambiguities": [String]()]
    }
}
#endif
