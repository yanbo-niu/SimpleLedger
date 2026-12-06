# 英文术语表（阶段 3）

用户给定的术语照用；“建议”列是用户术语表没覆盖、由我提议的译法。2026-12-06 用户确认：页面 Notes、三段 Not Converted／To Review／Recorded；资金往来 Non-Personal；当前余额合计 Total Balance；转录按钮用短版。其余建议照此表使用，用户可随时改。按钮和正文用 Sentence case，页面标题用 Title Case。

## 用户给定

| 中文 | 英文 |
|---|---|
| 简记 | SimpleLedger |
| 记一笔 | Add Entry |
| 原文记录 | Notes |
| 已转写／未转写 | Converted／Not Converted |
| 手动录入 | Enter Manually |
| AI 转写（单条） | Convert with AI |
| 批量 AI 转写 | Batch Convert with AI |
| 交易／账目 | Transactions |
| 实际收支 | Income & Expenses |
| 账户余额变动 | Balance Change |
| 账户 | Accounts |
| 总资产 | Total Assets |
| 主币种 | Primary Currency |
| 统计 | Stats |
| 外币往来 | Foreign Currency |
| 最近补充／待补充 | Recently Added／Pending |
| 支付方式 | Payment Method |
| 数据／导出／导入 | Data／Export／Import |
| 导出后删除数据 | Delete Data After Export |
| 设置 | Settings |
| 地区 | Region |

## 与 App 实际叫法的对应（建议）

| App 里的中文 | 建议英文 | 说明 |
|---|---|---|
| 历史记录（页面） | Notes | 用户术语“原文记录” |
| 未转录 | Not Converted | |
| 待确认 | To Review | 术语表未覆盖 |
| 已入账 | Recorded | 含 AI 确认和按原文自己填的 |
| AI 转录／转录 | Convert with AI／Convert | |
| 全部转录（N） | Convert All (N) | 底部按钮，按钮宽度有限 |
| 按原文自己填／自己填 | Enter Manually／Manual | 左滑按钮用短词 |
| 账本（页面） | Transactions | |
| 手动记账（＋） | Add Entry | |
| 实际个人收支 | Income & Expenses；字段名用 Amount | |
| 账户变化 | Balance Change | |
| 当前余额合计 | Total Balance（按币种分行） | 不同币种不相加，不用 Total Assets |
| 所在地 | Region | |

## 术语表没覆盖的核心词（建议）

| 中文 | 建议英文 |
|---|---|
| 资金往来 | Non-Personal |
| 兑换／转账 | Exchange / Transfer |
| 实际扣款 | Amount Charged |
| 余额调整 | Balance Adjustment |
| 上次同步余额 | Last Synced Balance |
| AI 理解 | AI Summary |
| 无需入账 | Don't Record |
| 待核对 | Needs Check |
| 支付习惯 | Payment Habits |
| 昨日支出（通知标题） | Yesterday's Spending |
| 原文 | Original Text |
| 候选 | Draft |
| 支出／收入 | Expense／Income |
| 个人支出／个人收入 | Personal Spending／Personal Income |
| 未指定账户 | No Account |
| 人民币支付（旧记录） | Paid in RMB |
| 初始余额 | Starting Balance |
| 每日提醒 | Daily Reminder |
| 更新日志 | What's New |

## 分类、账户类型、币种、所在地

| 中文 | 英文 |
|---|---|
| 正餐／饮料零食／食材／交通／订阅服务 | Meals／Drinks & Snacks／Groceries／Transport／Subscriptions |
| 学习费用／日常购物／娱乐／医疗健康／其他 | Education／Shopping／Entertainment／Health／Other |
| 家庭转账／兼职收入／奖学金/补助 | Family Transfer／Part-time Income／Scholarship/Grant |
| 押金退款／银行卡返现／其他退款／其他收入 | Deposit Refund／Card Cashback／Other Refund／Other Income |
| 银行卡／现金／交通卡／其他 | Bank Card／Cash／Transit Card／Other |
| 新币／日元／人民币／令吉／新台币 | Singapore Dollar／Japanese Yen／Chinese Yuan／Malaysian Ringgit／New Taiwan Dollar |
| 新加坡／日本／中国／马来西亚／台湾 | Singapore／Japan／China／Malaysia／Taiwan |

## 阶段 3 实际用法补充（2026-12-06）

| 位置 | 中文 | 英文 | 原因 |
|---|---|---|---|
| 页面标题、账户列表表头 | 账户 | Accounts | 单独的键 `page.accounts` |
| 字段名（候选、交易详情等） | 账户 | Account | |
| 字段名 | 备注 | Note | 避免和页面名 Notes 撞 |
| 账本顶部范围（分段） | 本月／今年 | Month／Year | 分段里放不下 This Month；其他地方仍用 This Month／This Year（键 `range.month`／`range.year`） |
| 记账页顶部类型（分段） | 兑换／转账 | Transfer | 分段里放不下；读屏仍念 Exchange / Transfer（键 `segment.exchange`） |
| 账户编辑页币种行小标签 | 主币种 | Primary | 标签放不下 Primary Currency（键 `badge.primary`） |
| 记账页“账户变化”右侧 | 默认与金额相同 | Same as amount | 原译文要折两行 |

