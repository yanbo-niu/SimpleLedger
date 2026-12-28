# SimpleLedger（简记）项目约定

本文件规定**怎么工作**：工作方式、数据安全红线、代码结构与命名、测试和文档规则。**做什么**（产品功能和财务规则）以 `PROJECT_PLAN.txt` 为准；**做到哪了**（版本、测试、已知问题、待办）以 `PROGRESS.md` 为准。三者冲突时先停下向用户说明，由用户决定。

2026-11-18 的 v2.10 整理中，本文件按用户授权重写：删去与 `PROGRESS.md` 重复的阶段流水账、与 `PROJECT_PLAN.txt` 重复的财务细则，新增代码结构与命名规范。旧版全文可在 Git 提交 `50b2ca3` 中查看。

## 一、每次开始前

- 完整阅读本文件和 `PROJECT_PLAN.txt`；`PROGRESS.md` 读“① 当前状态”“② 待办 / 进行中”和“③ 已完成记录”最上面几条，需要时再查对应版本或 `PROGRESS.backup.md`（2026-11-13 整理前的完整原文）。
- 核对 Git 状态和当前分支；只查看与本次修改直接相关的源码和测试，不通读整个项目（用户明确要求整体审查时除外）。
- 不假设旧聊天记录可用。如果 `PROGRESS.md` ② 里有“进行中”的小节（例如“2.10 整理进度”），先读它，从断点继续，不从头做。

## 二、工作方式（2026-11-07 用户要求，长期有效）

- 只做用户本次提到的修改，不重构、不优化、不改动无关代码，不重新处理已完成的版本。
- 小改动直接实施，无需先出方案；涉及数据模型、业务逻辑或会改变用户可见行为的取舍，先用大白话说明选项和推荐，由用户决定。
- 不一味同意用户：认为方案风险大、收益小时直接说。
- 只运行与改动相关的测试（如主页改动跑主页对应 UI 测试）；全量单元／UI 测试只在用户明确要求时运行。
- 用户本次要求与本文件或 `PROJECT_PLAN.txt` 冲突时，以本次要求为准完成任务，并在汇报中指出冲突点。
- 完成后更新 `PROGRESS.md`；`AGENTS.md` 和 `PROJECT_PLAN.txt` 不直接修改，需要时先列出建议，经用户同意后再改。
- 汇报用中文、简短：改了哪些文件及内容、跑了哪些测试及结果、`PROGRESS.md` 更新内容、对两份规则文档的建议（如有）；不贴大段代码，不复述需求。

## 三、授权与范围

- 原 29 阶段路线图（Stage 01–29）和 Stage 29 后的各项专项更新已全部完成，历史见 `PROGRESS.md`。之后的开发按**版本**进行：每个版本都要用户明确提出，范围以用户本次描述为准；完成后停止，不自动开始下一项。“下一已批准版本”没有授权时写“无”。
- 一次请求只做用户批准的那一项；完成一项、测试通过、文档更新都不等于下一项获批。纯文档或检查类请求只做该请求。
- 在现有 `SimpleLedger.xcodeproj` 中开发，不新建替代项目。
- 每完成一项（或长任务的每一批），在仓库可用且没有无关改动时创建本地 Git 提交，提交说明写清做了什么。不丢弃、覆盖或混入用户的无关改动（例如未提交的设计文档）；因此不能提交时说明原因。不自动推送。
- 长任务（多批次、可能中断）：在 `PROGRESS.md` ② 下建一个“vX.Y 进度”小节，每完成一批就写已完成事项、提交号和下一步。

## 四、数据安全红线

用户真机上有真实账目，覆盖安装必须完整保留数据。

- 不修改 SwiftData 数据模型（六个实体：`Item`、`LedgerTransaction`、`RawEntry`、`SGDAccount`、`PendingCandidateGroup`、`PendingTransactionCandidate`）、`ModelContainer` 配置、存储位置和 Bundle Identifier（`com.personal.SimpleLedger`）。确需改模型时先停下询问。模板 `Item` 虽然没用，但仍在库结构里，不能删。
- 不重建、清空或擦除数据库；迁移必须保守、幂等、可回滚，先用真实旧 schema 的独立测试库验证。
- 已经写进手机的值不能改：枚举原始值、`Models/CandidateStoredValues.swift` 里的状态字符串、分类代号（只能追加）、存进候选的提示原句（`CandidateIssueText`、`WorkflowRecovery` 的提示）、Keychain 服务名（`com.personal.SimpleLedger.openai`／`.deepseek`／`.anthropic`／`.qwen`／`.custom`）、AI 服务商原始值（`openai`、`deepseek`、`qwen`、`anthropic`、`custom`，只能追加）、UserDefaults 键（`ai.providerID`、各服务商模型键 `openai.supportedModelID`／`ai.model.deepseek`／`ai.model.anthropic`／`ai.model.qwen`／`ai.model.custom`、`ai.qwen.region`、`ai.custom.baseURL`、`accountBalanceLastSyncAt`、`transcription.rememberPaymentHabits`、`otherAI.waiting`（3.1「其他 AI」等待剪贴板：截止时间和剪贴板计数）、`transportReminder.state`（3.10 交通费提醒：开关、时间、默认账户、“没坐车”的日子、没存成功的内容；JSON，新增字段必须能读旧值）、`interface.style`（「界面」选择：`classic`／`beta`，只能追加））。改名只能改代码里的名字，不能改这些值。
- SwiftData 之外还有几个本机小文件，改动时同样要兼容旧内容：`Application Support/CandidateSummaries/summaries.json`（AI 理解）、`Application Support/Transcription/batch.json`（转录批次）、`Application Support/DailyNotifications/state.json`（通知防重）、`Caches/TranscriptionUploads/`（后台上传临时文件）、`Application Support/PendingRestore/`（3.6：已确认、等下次打开时替换的备份）、`Application Support/Chat/chat.json`（Beta 版的问答、回复关系和聊天里手动记的账的编号；回复关系还没做，阶段 3）；用户保存的备份文件格式 `SimpleLedgerBackup` 第 1 版，以后的版本必须仍能读。新增这类文件要在这里登记。
- API Key 只存 Keychain（仅本机解锁可访问、不同步），不写进源码、普通偏好、导出文件或日志。
- 所有金额用 `Int64` 分，任何环节不用 `Float`／`Double` 计算钱，所有求和防溢出。
- AI 只产生候选；任何 AI 结果都要用户明确确认才入账。余额、汇总、CSV 只由本地确定性代码计算。

## 五、代码结构与命名规范（2026-11-18 v2.10 新增）

### 目录

| 目录 | 放什么 |
|---|---|
| `SimpleLedger/`（根） | App 入口 `SimpleLedgerApp.swift`、`AppDelegate.swift`、`ContentView.swift`、模板 `Item.swift` |
| `Models/` | 只放 SwiftData 实体、存库用的枚举和常量（如 `TransactionTypes.swift`、`CandidateStoredValues.swift`） |
| `Finance/` | 财务核算、汇总、日期区间（`FinancialEngine`、`FinancialSummary*`、`LedgerRange`、旧数据迁移） |
| `Transactions/` | 正式交易的录入、编辑、删除、展示文字、金额解析（`SGDAmount`） |
| `Accounts/` | SGD 账户的保存、余额同步、余额调整计算 |
| `RawEntries/` | 原文保存、历史读取、原文删除、来源关联 |
| `Parsing/` | 发给 AI 的提示词与请求、AI 返回的解析与校验 |
| `Transcription/` | 转录流程、后台请求、候选保存／编辑／确认／撤销、恢复、支付习惯 |
| `Export/` | CSV 生成和导出后删除 |
| `Notifications/` | 每日通知的排程、内容、昨日统计 |
| `Settings/` | AI 服务商、Key 存储、连接测试、设置状态 |
| `Navigation/` | 导航目的地 |
| `Localization/` | 本地化工具：存库中文句与显示翻译（`AppText`）、日期格式（`AppDateFormat`）；界面文字在 `Localizable.xcstrings`（2026-12 英文本地化新增） |
| `Features/Chat/` | Beta 版的聊天页和底部入口 |
| `Features/<页面>/` | 只放界面（SwiftUI View）和该页面的界面控制器；共用界面组件放 `Features/Shared/` |
| `DebugSupport/` | 只给测试用的代码，整个文件包在 `#if DEBUG` 里；业务文件夹里不再放测试支持代码 |

### 规则

- **界面文件不放计算**：读数据、核算、校验、日期区间放到上面的逻辑文件夹；`Features/` 里只留显示和交互。
- **一个文件一件事**：文件名就是里面主要类型的名字；一个文件出现第二件不相干的事就拆出去。超过约 400 行的界面文件，按区域拆成 `页面名+区域.swift` 扩展（参考 `RawEntryHistoryView+Bars.swift`）。
- **命名**：类型用英文驼峰，表达职责而不是历史（例如 `AITransactionParser`，不要再用只代表一家服务商的 `OpenAI…`）；测试专用类型用 `StageNN…TestSupport`／`StageNN…TestIsolation`，UI 测试启动参数一律以 `-stage` 开头（`Stage15TestIsolation.isTestLaunch` 据此隔离偏好设置）。
- **不重复造轮子**，已有的统一入口必须复用：
  - 金额输入解析：`SGDAmount.cents(from:…)`（或 `parse`／`parseSigned`）；
  - 界面上的金额文字：`SGDAmount.display`／`displaySigned`、`AmountStyle.magnitude`／`compact`，统一写成 `SGD 1,226.00`；CSV 和 AI 提示词用纯数字；
  - 日期：存库和计算用新加坡日历 `LedgerTransaction.transactionCalendar`（`ParsingContract.calendar` 只是它的别名）；“现在／今天”一律从 `LedgerClock` 取（3.6 起按手机时间）；
  - 交易转核算输入、删除前余额预检：`FinancialLedgerReader.record`／`accounts`／`validateLedger`；
  - 候选状态字符串：`CandidateGroupState`、`CandidateValidationState`。
- **注释写现状，不写计划**：不写“以后／下一阶段会…”；涉及历史版本的约束写明版本号（如“2.7：…”）。
- **编译零警告**：新增代码不能引入编译警告（苹果 App Intents 元数据提示除外）。
- **第三方库**：默认只用系统框架和原生控件；加第三方库必须用户同意。现有例外只有开屏写字动画用的 Lottie（lottie-spm，v2.8）。

## 六、测试与验证

- 结束时保持项目可构建；环境允许时运行 iPhone 模拟器构建和相关测试，如实记录结果：首轮失败、补跑通过要写明，不能写成一次通过；环境阻碍时写具体原因。
- 单元测试在 `SimpleLedgerTests/`，UI 测试在 `SimpleLedgerUITests/`。新功能新建 `ReleaseXYTests.swift`（如 `Release210Tests.swift`）；已有测试文件名不改，因为进度记录引用了它们。
- UI 测试都带 `-skip-splash`（仅 DEBUG 有效）跳过开屏；用 `-stage…` 开关和独立 UUID 存储隔离，绝不碰用户的真实数据或偏好。
- 改了用户可见文字，要同步修改断言这段文字的单元测试和 UI 测试。
- 模拟响应只能证明提示词内容和本地处理，不能当作真实 AI 准确率；模拟器结果不能当作真机、通知送达、后台行为的验证。

## 七、版本号与更新日志

- 版本号格式“大版本.小版本”，写作 `vX.Y`；小版本每次 +0.1，1.9 之后是 1.10、2.9 之后是 2.10，不进位；大版本只在用户明确说时升。
- 每次更新同时改：`Features/Settings/ChangelogData.swift` 顶部新增一条中文更新日志、三个 target 的 `MARKETING_VERSION`（在 `SimpleLedger.xcodeproj/project.xcproj`）、`ChangelogUITests` 里写死的版本号。

## 八、不做的内容

- macOS、Mac Catalyst、iPad 专用功能；iCloud／CloudKit／跨设备同步、登录、后端服务器。
- 图表、AI 财务分析、预算、自动循环订阅跟踪、内置语音识别、投资建议、社交、广告。
- RMB 账户／余额、自动汇率查询、自动导入支付流水、复杂借贷／押金／AA 管理、XLSX。（完整备份恢复 3.6 已按用户批准实现。）
- 保存原文时、后台或联网恢复后自动调用 AI。（多币种在 3.0 规划中，见 `Design/UI-3.0-MultiCurrency/`，未获开发授权前不做。）

经典版的样子和规则不改（底层修复除外）；新功能只加在 Beta 版。

## 九、progress.md 编写规范（2026-11-13 用户要求，长期有效）

本节规定 `PROGRESS.md` 的格式；本文件其他地方对“PROGRESS 要记录哪些内容”的旧要求，与本节冲突时以本节为准。

### 固定结构（顺序不能变）

1. **① 当前状态**：一小段。当前版本号、所在分支和最新提交、正在做什么（没有就写“无”）、下一未完成阶段／下一已批准阶段（没有授权写“无”）、权威文档指引。
2. **② 待办 / 进行中**：checkbox 列表；长任务的进度小节（“vX.Y 进度”）和“真机验证清单”也放在这里，作为 ② 下的 ### 小节。`- [ ]` 未做、`- [x]` 完成后从这里删掉并写进 ③。未获授权的待办要注明“未授权”。
3. **③ 已完成记录**：按版本号从新到旧。同一版本的所有内容放在同一个版本标题下，不分散。不升版本的纯文档改动放在本部分末尾“文档类更新（不升版本）”，同样新的在上。
4. **④ 已知问题 / 遗留 bug**：一条一个问题，写清现象和影响；修好后删掉该条，并在对应版本记录里写“修复了 XX”。
5. **⑤ 重要决定与原因**：一条一个决定，格式“**决定**：原因”，写明是谁定的（如“用户确认”）和版本号。

### 每次完成任务后必须做

- 在 ③ **最上面**新增一个版本标题（最新的在前）；同一版本的追加改动直接加在该版本下面。
- 更新 ① 的版本号、提交号、当前状态；把 ② 中完成的项删掉，新产生的待办加进去。
- 新发现的问题加到 ④；做了需要解释原因的取舍加到 ⑤。
- 版本号：格式“大版本.小版本”，按本文件版本规则（小版本每次 +0.1，1.9 之后是 1.10；大版本只在用户明确说时升）。写法统一为 `vX.Y`。
- 日期：统一 `YYYY-MM-DD`（Asia/Singapore）；跨天写 `2026-11-12～13`。
- 提交号：写短哈希（7 位，用反引号）；尚未提交写“未提交（原因）”，提交后补上。

### 一条记录的标准模板

```markdown
### v2.4 — 2026-11-14 — 账本支持按商户搜索
- 提交：`abc1234`。用户要求；不改数据模型。
- 做了：账本顶部新增搜索框，按商户和描述过滤当前范围的交易。
- 改动文件：`Features/Ledger/LedgerView.swift`、`Features/Settings/ChangelogData.swift`、`project.xcproj`（版本号）。
- 测试：`LedgerSearchTests` 4 项通过；`SummaryUITests` 3 项通过。全量未跑。
- 未验证：真机。
```

- 每条以“- ”开头，**一条只写一件事、一行写完**，用人话，不写成段落。
- 必有：提交、做了什么、测试结果（跑了哪些、通过几项、有失败要写）。按需有：改动文件、未验证范围、与规则文档的冲突。
- 测试结果如实写：首轮失败、补跑通过要写明，不能写成“一次全部通过”。

### 禁止事项

- 不要改变上面五个部分的结构和顺序，不要新增顶层部分。
- 不要删除或改写历史记录（只能补充提交号或注明“后来在 vX.Y 修复”）；`PROGRESS.backup.md` 不修改、不删除。
- 不要写长篇大论：不贴代码、不贴日志、不复述需求；测试日志路径、详细失败过程不写进 `PROGRESS.md`。
- 不要编造提交号、测试结果或日期；不确定的内容单独问用户。

## 十、3.0 多币种（3.0 起生效）

本章 2026-11-21 经用户同意追加（底稿 `Design/UI-3.0-MultiCurrency/ADDENDUM_3.0.md`，按之后的用户决定更新）。3.0 合并到主分支之前，前面各节照常有效；合并后，前面各节与本章冲突的地方以本章为准。

**3.0 之前：** 不改数据模型（须先问）；不清空数据库；金额用 Int64 分；第八节“不做”里有 RMB 账户、自动汇率；3.0 目录未授权。

**3.0 起（分支 `multi-currency-3.0`）：**

1. 授权改数据模型，但必须做到：先备份（Git 标签＋用户导出 CSV）；首次启动自动快照；迁移前后条数、旧值、每账户余额一致，否则换回快照；用版本化迁移（`SchemaV1`／`SchemaV2`）；先在真实旧库上测试。已保存数据的含义不得改变。
2. 数据红线改为：不重建、不擦除数据库；**只有经用户在 App 里明确确认后，才能清空一次旧的正式交易**（升级到 3.0 时），清空前各账户余额写成初始余额并核对不变，原文和未确认候选保留，失败则什么都不改。
3. 不再属于“不做”：多币种账户、实际扣款／待补充、兑换／转账、所在地、只认 3.0 格式的 CSV 导入。仍然不做：汇率、换汇功能、手续费栏、逾期提醒、数字角标、单独的旅行页。
4. 币种和所在地只在 `Models/CurrencyTable.swift` 的两张表里定义（醒目注释）；AI 提示词、CSV 取值说明都由表生成；新增币种或地点只改这个文件。完成后检查其他地方没有写死币种名。
5. 金额仍用 Int64 最小单位，小数位写在币种表里，不用浮点。`SGDAccount` 是库表名，不改名；`SGDAmount` 已改名为 `Money`。
6. AI：模型只摘、代码来判（见 `PROJECT_PLAN.txt` 第十四节第 8 条）。一句话多笔各笔币种独立判断；币种不在表里或格式不对就重试一次，仍不行进失败流程，绝不默认成新币。
7. 界面：任何标记不得改变原排版；待补充用左侧细竖线；不加数字角标。
8. 版本：3.0 期间主线可继续发 2.x，每次发完并入 3.0 分支，需要改数据结构时先问；3.0 内部阶段不升版本号，全部验收后发 3.0；用户确认前不合并主分支。
9. 测试：覆盖币种、迁移、清空、待补充、兑换／转账、AI 含糊句子（PROPOSAL 第 10 节）；真实 AI 实测用 `SimpleLedgerTests/Fixtures/ai-eval-3.0.json` 和 `Release30LiveAIEvalTests`，只在用户提供 Key 时运行，Key 不进仓库。
10. 新增登记（补第四节）：UserDefaults 键 `location.current`（所在地，只能追加取值）；`Application Support/MigrationSnapshots/`（升级前的库快照，以及待清空标记 `clear-old-records-pending`）。币种代码、所在地代码已存进手机，只能追加、不能改名。
11. Bundle ID（2026-12-06 用户要求）：`multi-currency-3.0` 分支已改回正式版 ID `com.personal.SimpleLedger`、桌面名称“简记”，Xcode 里运行会装成正式版。手机上原来的 2.12 和“简记 Beta”（`com.personal.SimpleLedger.beta`）已按用户确认连同数据删除，手机上只有 3.0；Beta ID 不再使用。2026-11-27～12-06 期间的 Beta 安排是第四节“不改 Bundle Identifier”的唯一例外。

## 十一、给主对话的交接摘要（2026-12-09 用户要求，长期有效）

用户平时在另一个 Claude 对话（主对话）里讨论本项目，那边看不到本仓库。为了让主对话知道进度：

- 每次完成任务或暂停后，在 `PROGRESS.md` 最顶部（标题行之上）维护下面这段交接摘要。它是第九节“不新增顶层部分”的唯一例外，不属于 ①–⑤。每次整段覆盖，不累积历史。
- 同时在给用户的汇报最后原样输出这一段，方便用户直接复制给主对话。
- 用英文、短句，写给另一个 AI 看，不超过 15 行；只写事实，不编造提交号或测试结果。

```markdown
<!-- HANDOFF FOR MAIN CLAUDE CHAT -->
- Project: SimpleLedger (简记), native iPhone app, SwiftUI/SwiftData; repo github.com/yanbo-niu/SimpleLedger
- Updated: YYYY-MM-DD
- Overall status: (e.g. "3.0 feature-complete, not yet accepted/merged")
- Version / branch / last commit:
- Just done (1–3 lines):
- Tests run + result:
- Open bugs that matter:
- Waiting on user (decisions / device checks):
- Next approved step: (or "none")
- Public-facing changes (GitHub / README / demo): none / what changed
<!-- END HANDOFF -->
```
