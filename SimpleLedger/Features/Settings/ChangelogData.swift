import Foundation

/// One release in the in-app update log. Add a new entry at the top for each update.
struct ChangelogEntry: Identifiable {
    let version: String
    let date: String
    let notes: [String]

    var id: String { version }
}

enum ChangelogData {
    /// Newest first. Version numbers follow x.y; only the user decides a major release (2.0 on 2026-11-12).
    static let entries: [ChangelogEntry] = [
        ChangelogEntry(version: "2.2", date: "2026-11-13", notes: [
            "AI 解析支持多家服务商（OpenAI、DeepSeek 等）。"
        ]),
        ChangelogEntry(version: "2.1", date: "2026-11-13", notes: [
            "账本新增“昨天”，点击首页“昨天”的统计会直接进入昨天的账单。",
            "进入账本默认显示今天。",
            "没有记录的分类不再显示，页面更清爽。"
        ]),
        ChangelogEntry(version: "2.0", date: "2026-11-12", notes: [
            "全新界面：整体改为更接近苹果原生的风格，悬浮按钮使用玻璃质感，主按钮统一为蓝色。",
            "首页：日期显示在标题下方，输入框更大并显示字数；新增“昨天 N 笔支出”一行，点一下就能去看账本；右下角圆形“+”手动记账。",
            "历史记录：每条记录一张卡片，左滑可以直接“AI 转录”或删除；选择模式改为圆形勾选，底部悬浮操作栏。",
            "待确认：不用再点进单独页面，原文、AI 理解和每笔候选直接列出，修改马上自动保存；可以勾选多组一起批准，也可以左滑一组直接批准。所有候选仍然需要你确认后才入账。",
            "账本：顶部可切换今天／本月／今年／自定义，汇总卡片直接显示支出、收入和净收支，所有分类都会列出；点一笔交易可以看到“钱怎么动的”、来源和批准时间。",
            "手动记账：支出／收入／资金往来分段切换，大号金额输入，支付方式改为一排可点的按钮。",
            "账户：顶部显示余额合计和与上次同步的变化；记录余额调整时只要填银行 App 里看到的实际余额，简记会自动算出差额。",
            "导出、设置和更新日志页面也换成了新样式。"
        ]),
        ChangelogEntry(version: "1.11", date: "2026-11-12", notes: [
            "所有支持选择模式的列表（历史记录、账本）新增全选 / 取消全选功能，并显示“已选 X / 共 N 条”。"
        ]),
        ChangelogEntry(version: "1.10", date: "2026-11-12", notes: [
            "修复通知图标显示：锁屏通知里显示简记自己的图标，不再是默认格子图。",
            "修复通知文案未更新：每日提醒改为直接告诉你昨天记了几笔、净支出或净收入多少；有没转录或没确认的记录会先提醒你处理。"
        ]),
        ChangelogEntry(version: "1.9", date: "2026-11-11", notes: [
            "待确认页新增“AI 理解”说明：在原始记录下方用一段话告诉你 AI 是怎么填写这几笔账的，方便核对。",
            "设置页底部可以查看当前版本号和更新日志。"
        ]),
        ChangelogEntry(version: "1.8", date: "2026-11-08", notes: [
            "AI 生成的账目标题更简短，交通会写成“起点 → 终点”，店名单独放进“商家／地点”。",
            "账本里的金额固定显示在第一行右侧，标题再长也不会把金额挤到下一行。",
            "账户页改为显示“上次同步余额”和“当前余额”，可以手动同步，每 7 天也会自动同步一次。",
            "账户页底部新增汇总，一眼看出余额比上次同步多了还是少了。"
        ]),
        ChangelogEntry(version: "1.7", date: "2026-11-07", notes: [
            "首页重新布局：去掉重复的入口，手动记一笔改为右下角的圆形按钮。",
            "“历史记录”改为右上方的小按钮，有待处理的记录时会显示数量角标。",
            "待确认页的“批准”移到右上角，左上角可以“保存并退出”，“添加候选”放到列表最下方。"
        ]),
        ChangelogEntry(version: "1.6", date: "2026-11-05", notes: [
            "新增每日提醒：可选开启，默认每天早上 8 点提醒你处理昨天的记录、查看昨天花了多少钱。",
            "AI 会参考你以前确认过的付款方式，主动推荐最可能用的账户，你仍然可以随时修改。",
            "设置里可以关闭“记住我的支付习惯”，也可以一键清除，不影响已有账目。",
            "调大系统字号后，汇总页的日期等内容显示更完整。"
        ]),
        ChangelogEntry(version: "1.5", date: "2026-11-04", notes: [
            "可以把选定日期范围内的账目导出成 CSV 表格，用 Excel、WPS 或 Numbers 打开。",
            "导出并确认文件已保存后，可以选择删除这批已导出的账目。",
            "账本支持多选，一次删除多笔账目，删除前会再次确认。"
        ]),
        ChangelogEntry(version: "1.4", date: "2026-11-04", notes: [
            "新增 AI 转录：在设置里填入自己的 OpenAI API Key 并选择模型，可以测试连接。",
            "在历史记录里选中文字点“AI 转录”，一段话能自动拆成多笔账目。",
            "AI 的结果会先放在“待确认”里，你可以逐笔修改、补充或删除，确认无误后再批准入账。",
            "转录失败可以重试，中途退出也能接着处理，不会重复入账。"
        ]),
        ChangelogEntry(version: "1.3", date: "2026-11-04", notes: [
            "新增收支汇总：可以按天、按月、按年或自定义日期范围查看收入、支出和各分类金额。"
        ]),
        ChangelogEntry(version: "1.2", date: "2026-11-04", notes: [
            "新增账户管理：可以添加银行卡、现金、交通卡等新元账户，设置初始余额，账户余额自动计算。",
            "“自己花了多少钱”和“账户里少了多少钱”分开记录，替别人付钱、账户之间转账、充值交通卡都不会算成自己的消费。",
            "支持人民币支付：只记折合的新元金额，不会扣减任何新元账户。",
            "支持余额调整，以及一笔账里自己只承担一部分的情况。"
        ]),
        ChangelogEntry(version: "1.1", date: "2026-11-03", notes: [
            "首页改为“保存记录”：先把随手写的文字存下来，没有网络也能保存，以后再整理成账目。",
            "新增“历史记录”，可以查看每条文字和保存时间，也可以多选删除。",
            "一段文字可以对应多笔账目，删除其中一边不会误删另一边。"
        ]),
        ChangelogEntry(version: "1.0", date: "2026-11-02", notes: [
            "简记第一个版本：可以手动记一笔收入或支出，选择分类和日期。",
            "账目可以修改和删除。",
            "账本按日期分组显示，点开可以查看每笔账的详情。"
        ])
    ]
}

/// Reads the version from Info.plist (CFBundleShortVersionString, set by Marketing Version).
enum AppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
