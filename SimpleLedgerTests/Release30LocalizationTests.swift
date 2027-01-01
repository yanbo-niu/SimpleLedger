import Foundation
import Testing
@testable import SimpleLedger

/// 英文本地化 阶段 2 (2026-12-06, 用户确认): app-written sentences that are
/// stored on the phone keep their exact Chinese value whatever the language,
/// are translated only when shown, and every one of them is a key in the
/// string catalog. Run with `-testLanguage zh-Hans` (the simulator is English).
@MainActor
struct Release30LocalizationTests {
    private static let sourceRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func catalogKeys(_ name: String) throws -> [String: Any] {
        let url = sourceRoot.appendingPathComponent("SimpleLedger").appendingPathComponent(name)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try #require(json?["strings"] as? [String: Any])
    }

    /// Every stored sentence the app writes, by its exact Chinese value.
    private static var storedSentences: [String] {
        var all = Array(CandidateIssueText.fieldChecks) + [
            CandidateIssueText.checkAmount, CandidateIssueText.currencyAmbiguous,
            CandidateIssueText.currencyUnverified, CandidateIssueText.currencyMissing, CandidateIssueText.recordTransferManually,
            CandidateIssueText.cashLacksCurrency, CandidateIssueText.singleCurrencyAccount,
            CandidateIssueText.directionGuessed, CandidateIssueText.recordAdjustmentManually,
            "支付方式与收支方向或账户变化不一致，请核对。",
            "这笔记录尚需复核，未计入核算。",
            "旧记录的金额、账户方向或确认状态无法可靠迁移，请核对后再计入。",
            "旧账户或财务含义尚未确认，保留原关联，未计入核算。",
            "原记录尚未通过财务复核，本次修改未将其批准入账。",
        ]
        all += [ParsingError.invalidInput, .inputTooLong, .missingCredentials, .authenticationFailed,
                .rateLimited, .networkUnavailable, .timedOut, .cancelled, .requestFailed,
                .unsupportedCurrency].map(\.storedMessage)
        all += [TranscriptionError.persistenceFailed, .sourceChanged, .invalidStoredCandidate].map(\.storedMessage)
        return all
    }

    @Test func storedValuesAreTheOriginalChineseText() {
        #expect(CandidateIssueText.needsAccount == "请确认账户。")
        #expect(CandidateIssueText.currencyAmbiguous == "原文的币种符号可能指不同币种（如“¥”“$”），请确认币种。")
        #expect(CandidateIssueText.fieldChecks.contains("请明确交易日期。"))
        #expect(CandidateIssueText.fieldChecks.count == 24)
        #expect(WorkflowRecovery.interruptedMessage == "上次转录已中断，原文已保留。请主动选择记录后重新转录。")
        #expect(ParsingError.cancelled.storedMessage == "解析已取消，原文未改动。")
        #expect(TranscriptionError.sourceChanged.storedMessage == "记录状态或来源已变化，本次结果未保存，请重新查看历史记录。")
    }

    @Test func csvAndPromptNamesStayChinese() {
        #expect(TransactionCategory.meal.displayName == "正餐")
        #expect(TransactionCategory.scholarshipOrGrant.displayName == "奖学金/补助")
        #expect(SGDAccountType.transportCard.displayName == "交通卡")
        #expect(CurrencyTable.name("SGD") == "新币")
        #expect(LocationTable.name("TW") == "台湾")
        #expect(CurrencyTable.localizedName("XYZ") == "XYZ")
    }

    @Test func displayTranslatesKnownTextAndKeepsOtherText() {
        // With the Chinese test language a known sentence shows as itself.
        #expect(AppText.display(CandidateIssueText.needsAccount) == "请确认账户。")
        // User or AI text that is not in the catalog is never changed.
        #expect(AppText.display("午饭 12.5 现金") == "午饭 12.5 现金")
        #expect(AppText.display(nil as String?) == nil)
        // A stored sentence with a number goes through its template.
        #expect(AppText.display("有 3 笔候选内容不完整，已略过，请对照原文补充。")
                == "有 3 笔候选内容不完整，已略过，请对照原文补充。")
        #expect(AppText.display("有 笔候选内容不完整，已略过，请对照原文补充。")
                == "有 笔候选内容不完整，已略过，请对照原文补充。")
    }

    @Test func everyStoredSentenceAndTableNameIsInTheCatalog() throws {
        let keys = try Self.catalogKeys("Localizable.xcstrings")
        var names = CurrencyTable.all.map(\.name) + LocationTable.all.map(\.name)
        names += TransactionCategory.allCases.map(\.displayName) + SGDAccountType.allCases.map(\.displayName)
        names += [WorkflowRecovery.interruptedMessage, WorkflowRecovery.reviewMessage, "有 %lld 笔候选内容不完整，已略过，请对照原文补充。"]
        let missing = (Self.storedSentences + names).filter { keys[$0] == nil }
        #expect(missing.isEmpty, "Not in Localizable.xcstrings: \(missing)")
    }

    @Test func englishBundleNameIsSimpleLedger() throws {
        let keys = try Self.catalogKeys("InfoPlist.xcstrings")
        let entry = try #require(keys["CFBundleDisplayName"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: [String: [String: String]]])
        #expect(localizations["en"]?["stringUnit"]?["value"] == "SimpleLedger")
        #expect(localizations["zh-Hans"]?["stringUnit"]?["value"] == "简记")
    }

    @Test func chineseOrdinalStaysInChinese() {
        #expect(CandidatePresentation.ordinal(1) == "一")
        #expect(CandidatePresentation.ordinal(12) == "12")
    }

    /// 阶段 4: Chinese screens keep their exact patterns; other languages get
    /// a template the system lays out.
    @Test func datesKeepChinesePatternsAndBuildTemplates() throws {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (2026, 3, 2, 9, 5)
        let date = try #require(LedgerTransaction.transactionCalendar.date(from: parts))
        #expect(AppDateFormat.string(date, "yyyy年M月d日") == "2026年3月2日")
        #expect(AppDateFormat.string(date, "M月d日 HH:mm") == "3月2日 09:05")
        #expect(AppDateFormat.template(for: "M月d日 EEEE") == "MMMMdEEEE")
        #expect(AppDateFormat.template(for: "M月d日") == "MMMd")
        #expect(AppDateFormat.template(for: "yyyy年M月d日") == "yMMMd")
        #expect(AppDateFormat.template(for: "HH:mm") == "jmm")
    }

    /// 阶段 4 提示词 1.1 (2026-12-07, 用户确认): mixed Chinese/English input
    /// for everyone; the English summary rule only when the app is not Chinese.
    @Test func promptTakesMixedInputAndAddsEnglishRuleOnlyInEnglish() {
        #expect(ParsingContract.instructions == ParsingContract.baseInstructions)
        #expect(ParsingContract.instructions.contains("中文、英文或中英混写"))
        #expect(!ParsingContract.instructions.contains("中文记账候选提取器"))
        #expect(ParsingContract.englishSummaryRule.contains("summary 用简洁英文写"))
        #expect(!ParsingContract.baseInstructions.contains("【语言】"))
    }

    /// English currency names name one currency; plain "dollars" stays with
    /// the memo location as before.
    @Test func englishCurrencyNamesAreRecognized() {
        #expect(CurrencyMentions.classify("1200 yen") == .currency("JPY"))
        #expect(CurrencyMentions.classify("50 ringgit") == .currency("MYR"))
        #expect(CurrencyMentions.classify("30 yuan") == .currency("CNY"))
        #expect(CurrencyMentions.classify("200 NT dollars") == .currency("TWD"))
        #expect(CurrencyMentions.classify("10 Singapore dollars") == .currency("SGD"))
        #expect(CurrencyMentions.classify("10 dollars") == nil)
        let decided = CandidateCurrencyDecision.decide(statedCurrency: "JPY", currencyText: "yen",
                                                       originalText: "ramen 1200 yen", account: nil, location: "SG")
        #expect(decided == .init(currency: "JPY", doubt: nil))
    }

    /// 阶段 5: every key in use has an English translation (a plain string or
    /// both plural forms), never left empty.
    @Test func everyKeyHasEnglish() throws {
        var missing: [String] = []
        for (key, value) in try Self.catalogKeys("Localizable.xcstrings") {
            let entry = value as? [String: Any] ?? [:]
            // The empty key comes from Text("") and needs no translation.
            if key.isEmpty || entry["extractionState"] as? String == "stale" { continue }
            let english = (entry["localizations"] as? [String: Any])?["en"] as? [String: Any]
            let unit = (english?["stringUnit"] as? [String: Any])?["value"] as? String
            let plural = ((english?["variations"] as? [String: Any])?["plural"] as? [String: Any])
            let other = ((plural?["other"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
            if (unit ?? other ?? "").trimmingCharacters(in: .whitespaces).isEmpty { missing.append(key) }
        }
        #expect(missing.isEmpty, "No English: \(missing)")
    }

    /// 阶段 5: sentences already stored in Chinese on the phone (旧数据) have
    /// English in the app bundle, so an English user sees them translated.
    @Test func storedChineseSentencesHaveEnglish() {
        let untranslated = (Self.storedSentences + [WorkflowRecovery.interruptedMessage, WorkflowRecovery.reviewMessage])
            .filter { AppText.english($0) == $0 || AppText.english($0).unicodeScalars
                .contains { (0x4E00...0x9FFF).contains($0.value) } }
        #expect(untranslated.isEmpty, "Not translated: \(untranslated)")
    }
}
