import Foundation

/// Raw values are stable storage identifiers; Chinese labels are presentation only.
enum TransactionType: String, Codable, CaseIterable {
    case personalExpense
    case personalIncome
    case nonPersonalPayment
    case internalTransfer
    case balanceAdjustment
}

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

    static let expenseCategories: [Self] = [
        .meal, .drinksAndSnacks, .groceries, .transport, .subscriptions,
        .education, .shopping, .entertainment, .healthcare, .otherExpense
    ]

    static let incomeCategories: [Self] = [
        .familyTransfer, .partTimeIncome, .scholarshipOrGrant, .otherIncome
    ]

    var displayName: String {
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
        }
    }
}

/// State only: processing and offline retry workflows belong to later stages.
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
