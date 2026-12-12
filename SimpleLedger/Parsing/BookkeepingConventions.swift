import Foundation

/// 3.1（2026-12-12，用户选方案 A）：用户的记账说话习惯里，与输出格式无关的两条，
/// 只在这里写一份。App 内 AI 转录提示词（`ParsingContract.baseInstructions` 的 R1、R2）
/// 和「其他 AI」提示词（`OtherAIPrompt`）都从这里读取，内容一字不变。
/// 其余规则（R3–R6）写死了 JSON 字段名，或要求“不要提问”，只属于 App 内提示词。
/// ★ 修改这里会改变 App 内提示词：更新 `ParsingContract.promptVersion`、AI 记账说明和 PROGRESS。★
nonisolated enum BookkeepingConventions {
    /// R1 金额即实付实收。
    static let paidAmount = "金额即实付实收：用户写出的金额永远是实际付出或实际收到的钱。即使提到优惠、折扣、券、满减、会员价，也只是说明这已经是优惠后的价格，直接把该金额作为实付金额，不做任何加减计算。"

    /// R2 不推断优惠。
    static let noInferredDiscount = "不推断优惠：不要把任何金额理解成原价、优惠金额、抵扣额或优惠券面值；原文没明确说的优惠、折扣、返现、退款、退押金一律不要推断，也不要因此拆出额外候选、写进 description 或 notes。"
}
