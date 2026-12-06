import Foundation

/// Raw values are stable storage identifiers; Chinese labels are presentation only.
enum TransactionType: String, Codable, CaseIterable {
    case personalExpense
    case personalIncome
    case nonPersonalPayment
    case internalTransfer
    case balanceAdjustment
}

// MARK: - 分类定义（唯一集中处）
// 增减分类只改这里：case（存储代号，已发布的不能改名或删除，否则旧账目读不出）、
// expenseCategories／incomeCategories（显示顺序）、nameResource（中文名，也是
// 字符串目录的键）、aiHint（发给 AI 的一句说明）。手动录入、编辑、AI 解析、统计和
// CSV 都从这里读取。界面用 localizedName（跟随语言）；CSV、AI 提示词用 displayName
// （永远是中文，不随语言变）。
enum TransactionCategory: String, Codable, CaseIterable {
    case meal
    case drinksAndSnacks
    case groceries
    case transport
    case subscriptions
    case education
    case shopping
    case entertainment
    case healthcare
    case otherExpense
    case familyTransfer
    case partTimeIncome
    case scholarshipOrGrant
    case otherIncome
    // v2.5 新增的收入分类（追加在末尾，不影响已存代号）
    case depositRefund
    case cardCashback
    case otherRefund

    static let expenseCategories: [Self] = [
        .meal, .drinksAndSnacks, .groceries, .transport, .subscriptions,
        .education, .shopping, .entertainment, .healthcare, .otherExpense
    ]

    static let incomeCategories: [Self] = [
        .familyTransfer, .partTimeIncome, .scholarshipOrGrant,
        .depositRefund, .cardCashback, .otherRefund, .otherIncome
    ]

    /// Chinese name for CSV and the AI prompt; never depends on the language.
    var displayName: String { AppText.stored(nameResource) }

    /// On-screen name in the current language.
    var localizedName: String { String(localized: nameResource) }

    private var nameResource: LocalizedStringResource {
        switch self {
        case .meal: "正餐"
        case .drinksAndSnacks: "饮料零食"
        case .groceries: "食材"
        case .transport: "交通"
        case .subscriptions: "订阅服务"
        case .education: "学习费用"
        case .shopping: "日常购物"
        case .entertainment: "娱乐"
        case .healthcare: "医疗健康"
        case .otherExpense: "其他"
        case .familyTransfer: "家庭转账"
        case .partTimeIncome: "兼职收入"
        case .scholarshipOrGrant: "奖学金/补助"
        case .otherIncome: "其他收入"
        case .depositRefund: "押金退款"
        case .cardCashback: "银行卡返现"
        case .otherRefund: "其他退款"
        }
    }

    /// One-line meaning sent to the AI with the category list.
    var aiHint: String {
        switch self {
        case .meal: "正餐、外卖、饭店"
        case .drinksAndSnacks: "饮料、零食、咖啡奶茶"
        case .groceries: "做饭用的食材、超市生鲜"
        case .transport: "公交地铁打车等出行"
        case .subscriptions: "订阅、会员、话费等定期扣费"
        case .education: "学费、教材、课程、考试"
        case .shopping: "日用品、衣物、电子产品等购物"
        case .entertainment: "娱乐、电影、游戏、出游"
        case .healthcare: "看病、药品、保健"
        case .otherExpense: "其他支出，含银行手续费"
        case .familyTransfer: "家人给的生活费或转账"
        case .partTimeIncome: "兼职、补课、工资"
        case .scholarshipOrGrant: "奖学金、助学金、补助"
        case .otherIncome: "其他收入，如红包、奖励；原文明确说返现但不是银行卡返现的也归此"
        case .depositRefund: "仅原文明确说退押金或押金退回时使用；各种押金退回，包括但不限于 BCRS 饮料瓶罐押金、租房押金、设备或物品押金、共享单车押金"
        case .cardCashback: "仅原文明确说返现时使用；银行卡或信用卡返现"
        case .otherRefund: "仅原文明确说退款、退回或退货时使用；退货退款、订单取消退款等押金以外的退款"
        }
    }
}

/// Legacy per-transaction marker: manual = notRequested, AI posting = succeeded.
/// It is never approval evidence; see PendingCandidateGroup's receipt.
enum AIProcessingStatus: String, Codable, CaseIterable {
    case notRequested
    case pending
    case processing
    case succeeded
    case failed
}

enum ReviewStatus: String, Codable, CaseIterable {
    case notRequired
    case needsReview
    case approved
    case rejected
}

enum SettlementStatus: String, Codable, CaseIterable {
    case unsettled
    case partiallySettled
    case settled
}
