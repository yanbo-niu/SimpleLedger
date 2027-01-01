import Foundation

// =====================================================================
// MARK: - AI 记账说明（3.0，主页 ⓘ 弹出的说明页文字，唯一集中处）
//
// ★ 修改 AI 规则时，同步更新 AI 记账说明。★
// 这里的每一条都照着当前实际规则写：`ParsingContract.instructions`（发给 AI
// 的提示词）、`CandidateCurrencyDecision`（币种由代码判断）、
// `ParsingCandidateValidator`（提示词 1.0：兑换／转账、资金往来由 AI 填，
// 日期、分类、方向的兜底，表外币种只记消费原价）、
// `CandidateTransactionBuilder`（外币刷卡进待补充）、
// `AITransactionParser.retriesInvalidContent`（所有服务商格式不对时重发一次）。
// 币种、所在地、分类名从各自的表读取，不在这里写死。
// =====================================================================

struct AIBookkeepingGuideSection: Identifiable {
    let title: String
    let points: [String]

    var id: String { title }
}

enum AIBookkeepingGuide {
    static let title = String(localized: "AI 记账说明")

    static var sections: [AIBookkeepingGuideSection] {
        [
            AIBookkeepingGuideSection(title: String(localized: "什么时候会用 AI"), points: [
                String(localized: "在主页点“保存”，只把原文、保存时间和当时的所在地存在本机，不联网，也不调用 AI。"),
                String(localized: "在「历史记录」里点“AI 转录”，才会把选中的原文发给你在设置里选的 AI 服务。一起发送的只有：这条原文和保存时间、所在地、账户名称与类型（及账户里有哪些币种）、分类列表；开启“记住我的支付习惯”时，再附一段简短的习惯摘要。不会发送账户余额、其他原文或历史账目。"),
                String(localized: "AI 给出的只是待确认的候选，你确认后才入账。余额、统计和 CSV 都由 App 在本机计算。"),
                String(localized: "原文可以用中文、英文或中英混写，规则一样；“AI 理解”按 App 当前的语言写，标题、商家和备注保留原文的写法。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "金额"), points: [
                String(localized: "你写的金额就是实际付出或收到的钱，已经扣除了优惠。提到用了券、打折、会员价，也不会再加减或推算原价。"),
                String(localized: "你写的金额就是从你自己账户出去（或进来）的钱，分摊、AA、请客都已经算好。“两个人吃麻辣香锅花了9.3”就记一笔 9.3 的支出，不会除以人数，也不会问你的份额；别人之后还你钱，由你自己另记。"),
                String(localized: "金额照抄原文的数字，不查汇率、不换算。"),
                String(localized: "“五六块”这类说不准的数字不会被编成确定金额，会留空请你补上。"),
                String(localized: "金额写法有点乱（比如带了“元”“S$”或千位逗号）时，App 会先在本机整理；实在读不出的那一项留空，不影响同一条里的其他内容。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "“X 减 Y”和“X 加 Y”"), points: [
                String(localized: "“现金减 5.8”“银行卡减 12”的意思是账户 X 的余额减少 Y，也就是从这个账户付了 Y；不是减价、满减，也不是余额调整。“扣了”“付了”“花了”“刷了”同理。"),
                String(localized: "“现金加 50”“银行卡收到 50”表示这个账户多了这笔钱。工资、家里给的钱这类算收入。"),
                String(localized: "只有原文明确说“调整”“校正”“对账”“余额改为”时，才会被看作余额调整（这类由你手动记，见下文）。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "币种"), points: [
                String(localized: "AI 只负责照抄原文里写出的币种词（如\(currencyWordExamples)），用哪个币种由 App 判断，每一笔分开判断。"),
                String(localized: "原文写了币种，就按写的记。"),
                String(localized: "没写币种时：如果这笔用的是只有一个币种的现金账户，就用那个币种；否则按这条原文保存时的所在地的默认币种记（\(locationDefaults)）。在设置里改所在地，只影响之后保存的原文。"),
                String(localized: "没写币种、而付款或收款的账户里又没有所在地的币种时（比如在新加坡写“小明微信给了我20”，微信里只有人民币），会先问你是哪种钱，不替你猜。"),
                String(localized: "“块”“元”不算币种。“$”“¥”按所在地判断：所在地的币种用这个符号（比如在新加坡写“$”就是新币）就直接用；对不上时才请你确认。"),
                String(localized: "消费用的是 App 里没有的币种（比如美元、澳元）：照原价记下（USD 100.00），要选一个实际扣款的账户，不能是现金。没写实际扣了多少就标为“待补充”，不算进任何合计；填了以后，按实际扣的币种和金额，算在消费那天。App 不会换算。兑换、转账、代付不支持这些币种，会标为转录失败，原文保留。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "账户怎么推断"), points: [
                String(localized: "原文写明的账户或支付方式最优先，包括“不用交通卡”这类排除。"),
                String(localized: "没写时，按整句的意思和账户类型推断：刷卡、Apple Pay、PayNow、自动扣款等通常是银行卡（只有一张时直接用它）；坐公交地铁且有交通卡时，可能建议交通卡；现金收付对应现金账户。"),
                String(localized: "开启“记住我的支付习惯”后，App 会从你确认过的记录里记下“哪类交易常用哪个账户”（只记账户和类别，不记原文和金额），转录时交给 AI 参考；你手动改过的选择分量更重。习惯只是参考，原文写明的账户永远优先。关闭后不再收集，也不再使用。"),
                String(localized: "有多张银行卡又没写哪张时，先按你的支付习惯猜一张；没有可参考的习惯就留空，显示为未指定。这不算问题，确认前你可以自己选。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "外币刷卡与待补充"), points: [
                String(localized: "用银行卡付了一笔卡里没有的币种：先按原币金额记下，实际扣款标为“待补充”，卡的余额暂时不变。银行实际扣款后，在账本里点开这一笔，按账单填上，填了才从卡里扣。"),
                String(localized: "卡里本来就有这个币种，就直接从这个币种扣。"),
                String(localized: "现金账户里没有这个币种却要花钱时，确认会被拦下，请先在记账页选「兑换／转账」记一笔兑换。"),
                String(localized: "交通卡和“其他”账户只有一个币种：用别的币种消费时，账户按它自己的币种扣（比如微信是人民币），和银行卡一样先标“待补充”，之后在账本里点开这一笔填。"),
                String(localized: "用一种币种买东西、账户扣了另一种币种，仍然是一笔普通支出，计入统计；只有把自己的钱换成另一种币种，才算兑换。"),
                String(localized: "原文同时写了消费金额和账户实际扣了多少（比如“花了8新币，微信付了41.33元人民币”），两个数都会直接填好：支出按新币记，微信按人民币扣。"),
                String(localized: "App 不做汇率换算；实际扣款只用原文写的或你自己填的数。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "收入、退款、押金和返现"), points: [
                String(localized: "工资、兼职、奖学金、家里给的钱、红包等算收入，从收入分类里选最贴切的一项（\(incomeCategoryNames)）。"),
                String(localized: "只有原文明确说了退款、退押金或返现，才会归到下面三类，都按收入计，不冲减原来的支出：押金退回（包括 BCRS 瓶罐押金、租房押金等）→“\(TransactionCategory.depositRefund.localizedName)”；银行卡或信用卡返现 →“\(TransactionCategory.cardCashback.localizedName)”；退货、取消订单等其他退款 →“\(TransactionCategory.otherRefund.localizedName)”。"),
                String(localized: "买饮料含 BCRS 押金时，押金算进这次支出，不单独记一笔。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "兑换／转账和资金往来"), points: [
                String(localized: "取现、自己两张卡互转、给交通卡充值、换汇，AI 会直接填成一笔「兑换／转账」，写好转出和转入两个账户；两种币种之间的兑换，两边的金额照抄原文，只写了一边时另一边标为待补充。规则和记账页的「兑换／转账」一样，比如转入的现金或银行卡里没有这个币种时，确认后自动加上。"),
                String(localized: "“给小明20”“转给小明20”“给小明买礼物花了50”都是你自己的支出；“小明给了我20”是收入。只有同时说了你替他付、他又把钱给回你（比如“替小明买饭花了20，他微信给了我20”），才按代付记成一出一进两笔。"),
                String(localized: "替别人付钱、借钱给别人、朋友还钱、收回代付，AI 会填成「资金往来」：只记账户里钱的进出，不算你的收入或支出，也不追踪谁欠谁。原文没说是哪个账户时，金额照样记下，确认前请你选一个账户。"),
                String(localized: "余额调整仍由你到账户页手动记；AI 遇到时会在候选上提示，这一笔不入账，可以删掉。")
            ]),
            AIBookkeepingGuideSection(title: String(localized: "AI 不确定时"), points: [
                String(localized: "原文里完全没有金额时，金额留空，请你补上；补齐之前不能确认。"),
                String(localized: "看不出是支出还是收入时，先按支出记，并在卡片上标出来请你核对。"),
                String(localized: "日期没写或不确定时，用这条原文的保存日。"),
                String(localized: "分类、标题、商家等次要信息，AI 直接给出最合适的一项（不确定或方向不对时记为“\(TransactionCategory.otherExpense.localizedName)”或“\(TransactionCategory.otherIncome.localizedName)”），不会为此追问，你可以自己改。"),
                String(localized: "币种符号对不上所在地、或原文里找不到 AI 说的币种时，会请你确认币种。"),
                String(localized: "AI 返回的格式对不上时（所有服务商都一样），会自动重发一次；仍不行，这条原文标为转录失败，原文保留，可以稍后重试。网络断开、超时或服务器出错时不自动重试，原文保留，你可以稍后再点转录。"),
                String(localized: "每组结果附一句“AI 理解”，方便你核对。不管多确定，都要你确认后才入账。")
            ])
        ]
    }

    /// e.g. “新币”“日元”… plus the ambiguous symbols, from the currency table.
    private static var currencyWordExamples: String {
        CurrencyTable.all.map { "“\($0.localizedName)”" }.joined(separator: "") + "“\(CurrencyTable.all[0].code)”"
    }

    /// e.g. 新加坡 → SGD、日本 → JPY, from the location table.
    private static var locationDefaults: String {
        LocationTable.all.map { "\($0.localizedName) → \($0.defaultCurrency)" }.joined(separator: AppText.listComma)
    }

    private static var incomeCategoryNames: String {
        TransactionCategory.incomeCategories
            .filter { ![.depositRefund, .cardCashback, .otherRefund].contains($0) }
            .map(\.localizedName).joined(separator: AppText.listComma)
    }
}
