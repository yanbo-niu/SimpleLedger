# SimpleLedger（简记）开发进度

最后更新：2026-11-03（Asia/Singapore）

## 当前授权与状态

- 当前请求：用户明确授权 **仅 Stage 13（SGD 账户数据模型）**。完整阅读三份文档，核对已有模型、旧 schema、测试、Git 和历史日志，确认 Stage 12 已完成；初始工作区干净，`HEAD = 0ec07cb`。本次账户模型范围已完成；主计划允许逐步落地的两层交易字段仅记录设计边界，未迁移旧财务数据或实施后续功能。
- 权威规范：根目录 `PROJECT_PLAN.txt`，Version 4.0，共 **29 阶段**；保留 3.0 两层财务规则，新增语义长文、强制候选批准及每日通知。旧 8/20/28 阶段路线图已替代，但历史结果原样保留。`AGENTS.md` 是执行规则，本文件是实际进度与证据；每次新会话和开发前完整阅读三者，不能依赖旧聊天。
- **Stage 13 本次获批的账户模型范围已完成，授权已用完；下一已批准开发阶段：无。Stage 14 未获授权。**
- 下一未完成阶段：**Stage 14（账户管理与简洁交易编辑入口）**；不得自动开始。两层交易字段及迁移须在后续获批范围内逐步落地，不能把 Stage 13 账户测试当作财务核算已通过。
- 已完成：Stage 01–12，以及 Stage 13 本次账户模型范围。**Stage 14–29 全部未开始、未获开发批准，未运行对应验收测试。** 需求写入计划不等于批准开发。一次请求最多实施一个明确获批阶段，完成后停止。
- 历史说明：中文首页和导航是在原 8 阶段计划的 Stage 1 请求下完成的，之后核对为 Stage 01–03；Version 4.0 保留 Stage 01–11 的编号、实际成果、日期和验证。这不表示文档请求获准推进多个阶段，也不要求重做实现。
- 最近应用验证（本次实际运行）：2026-11-03 Stage 13 iPhone 模拟器构建成功；63 项单元／持久化全部通过。修正新增迁移测试辅助对象的 actor 隔离警告后，仅补跑受影响的 1 项测试并通过，新增警告消失。真实库 9 条原文、11 笔交易、0 条 Item 的既有字段摘要不变，账户表为空，没有自动创建账户。本次未运行 UI／真机验收，Stage 01–12 历史结果保留。

## 新会话交接：现状与新版要求

- 现有项目：`SimpleLedger.xcodeproj`；应用在 `SimpleLedger/`，包括 `Models/`、`Transactions/`、`Features/Home/`、`Features/Transactions/`、`Features/Ledger/` 和 `Navigation/`。单元／持久化测试在 `SimpleLedgerTests/`，UI 测试在 `SimpleLedgerUITests/`。继续使用现有项目、配置和本地 SwiftData 容器。
- 已验证完成：`LedgerTransaction`、整数分金额与固定分类、手动新增／编辑／删除、按新加坡日期分组的账本及交易编辑入口、独立 `RawEntry` 模型、首页保存原文、Stage 10 历史列表、Stage 11 原文多选确认删除及 Stage 12 一对多来源维护/独立删除安全。Stage 13 已新增 SGDAccount 数据模型；模板 `Item`、交易、RawEntry 和账户共用原本地容器；账户与设置仍为占位页，尚无 AI 网络服务、账户核算、汇总或导出。
- 现有财务存储仍为 `amountCents`（个人收支用正数幅度）＋`type`＋可选 `sourceAccountID`／`destinationAccountID`，账本按类型显示符号；已有独立 `SGDAccount`，尚无交易 `actualAmountCents`、独立账户变动或 `paymentMethod` 持久字段。账户使用唯一 UUID、名称、四种类型、可选别名数组和 Int64 初始余额，固定 SGD；没有账户管理界面或计算。账户模型兼容测试不证明新版双层核算正确；本次按主计划“可逐步落地”保留后续字段迁移，旧财务字段及可空账户引用未改。
- 首页已改为“保存记录”，保存非空白完整原文及真实当前时间，成功才清空，失败保留并提示中文错误；未点击保存的文字仍为内存草稿。“已保存记录”原入口仍指正式账本交易，不是原文历史。已有 `originalInput` 是手动表单快照，不能当作 RawEntry 来源关联。
- 保存原文只调用本地 SwiftData，不发 AI 请求、不入账，也不依赖网络状态。Stage 08–11 已完成；历史默认未转录，成功状态单列已转录，其余状态保留并标明；两类均支持原文多选确认删除，不删除正式交易。Stage 12 已提供仅关联已有交易的服务、来源快照、历史 ID 保留和冲突保护；没有面向用户的关联/转录/批准入口。实际关闭网络的飞行模式验收尚待手动执行，未将无网络依赖的代码检查表述为已完成断网实测。
- 未来历史为“未转录/待确认/已入账”三个分区；当前仍为两类，三分区未实现。Stage 21 只做语义长文解析验证；Stage 22 接入用户主动单条/批量 AI 转录，将多笔候选先持久保存到本地；Stage 23 才提供逐笔编辑/增删和明确批准整组发布；Stage 24 完善恢复和幂等批准。全部 AI 候选均须批准，不能只对歧义项复核。相对日期以每条原文创建时间及 `Asia/Singapore` 为准，保存/后台/联网恢复均不自动转录。
- 新版 AI 按完整含义和上下文处理长段落，不用固定关键词表判定；候选分别表达 actual、0～2 条 SGD 账户变动、支付方式、分类/用途及歧义。本地严格校验；提供真实账户稳定引用/名称/类型，唯一银行账户且明确卡付时匹配，未说明来源则留空，重要歧义待复核，不编造账户或模糊数字交易。仅 RMB 数值缺 SGD 等值不能换算；仅“微信”不能认定人民币支付，可选账户缺失本身不构成歧义。
- 待确认候选不影响余额、财务汇总、昨日完成支出或 CSV；原文/候选组/候选/正式交易保留稳定来源链，批准时一致保存正式交易与完成凭据，重复点击、重启、重试不重复发布。既有手动保存的正式交易保留已确认含义，不因新流程复制或回退；这些新增候选/批准能力尚未实现。
- CSV 取代 XLSX，按所选含端点日期范围导出正式交易。Stage 26 可选删除默认保留，先由用户确认文件已保存，再二次危险操作确认并显示笔数；仅删除本次导出交易 ID 快照，不重新按日期查询、不删除原文，取消不删，余额须重算。独立账本批量删除属于 Stage 27。
- Version 4.0 CSV 每行一笔已批准有效正式交易，排除未转录/待确认；保留 actual、支付方式、两个账户各自名称/有符号变化，以及日期、内容、类型/用途、类别、商家、备注、适用复核/结清信息，可加稳定交易 ID。不可只导出账户变化总和，也不可把双账户转账拆成两笔消费；人民币与未指定可辨，金额为数值且不嵌入 `S$`。
- Stage 28 新增可选每日本地通知，默认启用时间为新加坡 08:00，可改时/关闭，每自然日最多一次且不提前。昨日按新加坡前一自然日；相关未转录/待确认优先提醒，否则报告已批准个人支出笔数/总额，包含人民币消费、排除非个人及转账。iOS 无法保证定点后台重算，无法保证新鲜时用通用提醒，打开 App 实时计算；通知、设置/权限/排程均尚未实现。最终回归/迁移与 iPhone 交付移至 Stage 29。
- 原文与正式交易分别管理；删除任一侧不自动删除另一侧，关联必须安全。只保留 iPhone 本地数据，不添加云同步；CSV 不代表已具备完整恢复能力。
- Stage 01–13 的实际验证和手动验收说明保留在下方。历史段落里的“本次”指当时开发阶段；旧首页行为、两类历史、金额约定、未跟踪主计划及当时的下一阶段均是历史事实，当前范围和授权以本页顶部及 Version 4.0 阶段表为准。

## Version 4.0 财务规则、确认流程与待实施影响

以下为用户新版主计划的要求；其中 SGDAccount 基础模型已在 Stage 13 验证，**两层交易迁移、核算及候选等流程仍未实现、未运行相应验收**。不撤销已完成阶段，也不授权后续开发。

- 实际个人收支使用有符号 `Int64 actualAmountCents`：负值为个人消费，正值为个人收入，0 为无个人收支的资金往来。个人支出取负值绝对值合计、收入取正值合计、净额取有符号合计；分类仅归集真实个人收支，actual=0 可用用途标签／说明。
- 每笔另有 0～2 条账户变动，每条为稳定 `accountId`＋有符号 `Int64 deltaCents`。SGDAccount 有稳定 ID、名称、类型和初始余额；余额仅由初始余额和已批准有效正式交易变动推导。账户变动总和不必等于 actual，两层分别检查，所有金额转换及算术校验精度、符号、范围和溢出；未转录/待确认不影响核算。
- 正常个人收支明确一个 SGD 账户时默认同额变动；未指定账户时 actual 仍有效但无账户变动，不凭空创建账户。仅在用户明确说明时允许实际收支与账户变化不同，界面用主金额加可展开账户变化，避免重做常规表单或增加大量交易类型。
- 人民币支付是独立支付方式，使用用户提供的 SGD 等值计个人消费、无 SGD 账户变动；与“未指定账户”分开标记，不建立人民币账户、不管理 RMB 余额、不查询汇率。切换为／离开 SGD 账户支付时，actual 保持不变并正确移除／新增旧账户影响。
- 非个人代付是 actual=0、账户负变化；收到 SGD 并给对方 RMB 是 actual=0、账户正变化。人民币偿付不计新增 SGD 收入；只保留适用备注／结清信息，不扩展复杂债务系统。
- 取现、交通卡充值及自有账户转账为 actual=0，两个账户一减一增、转账守恒；充值不计交通消费。余额调整按明确账户变动记录，不进入个人收支。
- 部分承担允许同笔不等额，例如个人承担 S$10、银行扣 S$20，则 actual=-1000 分、delta=-2000 分；朋友之后归还 S$10 为 actual=0、delta=+1000 分。退款 S$20 按本版正向收支记 actual=+2000 分、到账账户 delta=+2000 分并备注退款，不做自动分类冲减或独立退款追踪。
- 兼容迁移须保留旧交易、稳定 ID、原文和 RawEntry。把已知个人收支映射为有符号 actual、明确账户影响映射为变动；无法可靠推断的旧特殊记录保留原数据并标待复核，不猜测或擅自增删资金变动，不擦库或重建项目。重大迁移先准备安全方案并做小范围测试。
- 强制确认：AI 先输出本地持久候选，用户可逐笔改日期/类别/描述/actual/账户变动/支付方式，删除错误项并添加遗漏项，明确批准最终组才入账。清晰候选也不能跳过批准；候选隔离于余额/汇总/CSV，批准和重试幂等、失败不留半组有效账目、不覆盖已编辑候选。候选全删可明确结束为无需入账，不伪造交易。
- 候选校验分为安全保存与最终入账两层：结构安全但缺金额/语义未定可以保存待补充，未知留空，不用 0 或假账户代替；通过最终校验并获批准前不得发布。
- 昨日规则：前一新加坡自然日 00:00（含）至今日 00:00（不含），只计交易日期属于昨日且 actual<0 的已批准有效正式交易数量/绝对值合计。昨日创建的原文未转录/处理中/失败/待确认，或未批准候选的交易日期为昨日，均提醒处理未完成；候选日期未知按来源创建日保守判定，不猜日期。全部处理完才报告完成支出，零笔为 SGD 0.00。
- 提前排程时“昨日”按目标通知的新加坡日期确定，不用排程日的昨日数值套未来日期；通用提醒打开后按应用当日实时统计，历史通知明确对应统计日。
- 通知规则：用户选择启用后默认 08:00（Asia/Singapore），可改时/关闭，需权限，每自然日最多一个摘要/提醒安排且不提前。改时/重启持久防重，关闭取消；当日时间已过或触发状态不确定保守从次日安排。未完成优先提醒；已完成可报笔数/总额，RMB 消费计入，actual=0 不计。不能保证新鲜时用通用本地提醒与 App 内实时摘要，不能承诺通知时定点重算或准点交付，不增加后台服务/账号/云同步。
- 阶段影响：Stage 10–11 保留历史；12 关联安全及未来草稿兼容；13–17 财务模型/核算/迁移测试；18–19 汇总/昨日统计；20 安全配置；21 语义长文多笔解析；22 主动转录/候选持久化；23 全候选编辑/明确批准；24 恢复/幂等批准；25 已批准交易 CSV；26–27 安全删除；28 每日通知；29 综合回归/迁移与 iPhone 交付。具体范围见下表及主计划第十三节。

## 2026-11-03：Version 4.0 综合主计划更新（仅文档）

- 授权：仅更新三份根目录文档，纳入本次 A–I 需求；用户的“Continue”继续本次文档任务，不构成 Stage 12 开发授权。完成后停止，不启动任何阶段。
- 初始 Git：`HEAD = 44182f2`，已跟踪文件干净，仅原有 `PROJECT_PLAN.txt` 未跟踪。此次用户明确将主计划列入更新/提交范围，因此将 Version 4.0 主计划与两份 Markdown 一同纳入本地文档提交，解决历史上仅克隆仓库无法取得主计划的交接限制；不改写旧提交或历史文档记录。
- 完成核查：先完整读取三份原文，再检查项目结构、源码、测试、近期提交和现存 `/tmp/SimpleLedger-Stage*` 历史日志。Stage 01–03 项目/中文首页/导航、04–07 交易模型/手动操作/分组账本、08–09 RawEntry/首页保存、10 历史、11 原文批量删除均与记录相符。Stage 11 实际提交 `44182f2df6b1ea2032b0222dfd46eb00ac94125f` 已补入引用表；最后历史结果为构建成功、48 项单元及 7 项 UI 最终通过，仍保留失败/补跑细节。
- 主计划修订：Version 3.0 → 4.0；现行状态从过时的 Stage 09 更新为 Stage 11 完成。保留两层精确整数分模型、RMB 支付及非个人资金规则；增加完整语义/真实账户上下文、长文多笔、三分区、候选本地持久化、全量人工批准与幂等恢复，及昨日支出/可选每日本地通知。Stage 12–27 保留职责并细化，Stage 28 改为通知，原最终回归/迁移/交付移至 Stage 29；已完成阶段不重编号。
- 文档分工：`PROJECT_PLAN.txt` 为权威完整需求/29 阶段；`AGENTS.md` 同步执行边界及财务/批准/通知规则；本文件同步现状、待实施影响、阶段表、提交证据和授权。历史 Stage 01–11 正文、日期、测试数量、失败/重跑、日志路径和手动验收保持原样。
- 本次验证：核对 01–29 阶段连续、01–11 完成、12–29 未开始且下一已批准为“无”；逐项核对 A–I 与三份现行文档一致，检查差异及 `git diff --check`，对比受保护文件 SHA-256 快照。本任务只编辑三份文档，37 个非界面状态文件（含 Swift、测试、项目配置）摘要不变；Stage 01–11 历史正文及已完成阶段表逐字保留。没有启动应用、运行新构建/单元/UI 测试或访问数据库；所有应用通过结果均沿用已核实历史证据。
- 差异例外：检查发现 Git 已忽略、未跟踪的 Xcode `UserInterfaceState.xcuserstate` 在任务期间发生变化；本任务未写入该文件，未恢复/覆盖该外部界面状态，也不纳入提交。此项不属于 Swift 源码、测试或项目构建配置变化。
- 平台限制：只读查阅 Apple 本地通知和后台任务最早启动时间文档（来源见主计划第九节），记录不保证定点后台重算的限制；通用提醒加应用内实时结果是计划方案，通知能力未实现/未验证。UI-01、真机、实际断网及其他历史限制继续保留；无本次新应用验证结论。
- 文档验收方法：对照主计划第三至十节及第十三节检查财务分层、全部候选批准、语义账户匹配、通知口径/降级和 29 阶段；核对差异仅三个指定文件、历史正文未改、阶段引用齐全；确认 Stage 12 下一未完成但未获授权。本次无需运行应用或写入数据。
- 本地提交说明：`Update master plan to Version 4.0 with approval workflow and daily notifications`；提交仅含三份文档，实际哈希在最终报告给出，后续再补齐自引用，不推送或改写 Git 历史。

## 2026-11-02：Version 3.0 文档同步（非开发阶段，历史记录）

- 授权：仅同步文档；改动文件为 `AGENTS.md`、`PROGRESS.md`。主计划、Swift、测试、Xcode 配置及现有数据库均不修改，Stage 10 未开始，下一已批准开发阶段为“无”。
- 初始 Git：`HEAD = 33469bb`（Stage 09），已跟踪文件干净；用户替换的 `PROJECT_PLAN.txt` 仍未跟踪。保持其内容和未跟踪状态，本次文档提交只包含两份 Markdown。**交接限制：仅克隆／检出 Git 无法取得主计划，后续会话须确认根目录 Version 3.0 实际存在。**
- 已处理的不一致：权威版本由 2.0 更新为 3.0；已完成基线由旧 01–07 更新为 01–09；移除当前指引中“Stage 09 待改首页”的过时表述；路线图引用从旧第九节改为第十三节；更新旧 CSV 字段及“外币只作备注”等不充分规则，补齐 Stage 09 提交 `33469bb`。历史记录保留当时版本、结果及限制。
- 保留的实现差距：源码和旧模型注释仍遵循正数 `amountCents`／类型规则，尚不具备新版 actual、独立变动及支付方式；这是 Stage 13–17 的待实施项，不在文档任务中回退、重写或迁移 Stage 01–09。Stage 14 查看账户与完整核算的依赖按 Stage 15–17 逐步完成，不提前声称余额正确。
- 验证：完整阅读三份文件，核对相关源码／测试和 Git 引用；核对阶段表为 01–28、01–09 已完成、10–28 未开始／未获批；检查历史证据保留、文档差异及 `git diff --check`，比较主计划／源码／测试／项目配置内容摘要。未运行应用构建或单元／UI 测试，未启动应用或操作数据库；应用验证均沿用历史记录。
- 现行文档与主计划未发现阻止同步的规则冲突；UI-01、实际断网／真机未验收等历史限制继续保留，新财务模型及迁移未经验证。
- 文档验收方法：对照主计划第四至十节和第十三节核对两层金额、支付方式、迁移及阶段表；检查 Git 差异仅两份 Markdown、主计划摘要不变；确认下一未完成 Stage 10、下一已批准“无”。本任务无需运行应用或写入数据。
- 本地文档提交说明：`Align documentation with Version 3.0 financial model`；实际哈希在完成报告给出，后续更新补齐，不为自引哈希改写历史，不推送。完成后停止。

## 已完成阶段的 Git 引用

| 阶段 / 记录 | 本地提交 | 提交说明 |
| --- | --- | --- |
| Stage 01–03 | `3cf8c3a` | `Record verified iPhone scaffold, Chinese home, and placeholder navigation` |
| 旧计划文档建立 | `4c7e4e8` | `Document project rules and 20-stage development progress` |
| Stage 04 | `1b320b9` | `Add Stage 04 SwiftData transaction models and persistence tests` |
| Stage 05 | `be27f7c` | `Add Stage 05 manual transaction entry and local persistence` |
| Stage 06 | `033470c` | `Add Stage 06 transaction editing and deletion` |
| Stage 07 | `a44132b` | `Add Stage 07 grouped ledger and transaction access` |
| 新版计划文档切换 | `ec2590e` | `Align project guidance and progress with 28-stage master plan` |
| Stage 08 | `02e1472` | `Add Stage 08 independent RawEntry model and persistence tests` |
| Stage 09 | `33469bb` | `Add Stage 09 local raw entry saving from home` |
| Version 3.0 文档同步 | `d2bcf3c` | `Align documentation with Version 3.0 financial model` |
| Stage 10 | `a251a02` | `Add Stage 10 raw entry history screen and verification` |
| Stage 11 | `44182f2` | `Add Stage 11 raw entry selection and safe batch deletion` |
| Version 4.0 文档更新 | `89349c1` | `Update master plan to Version 4.0 with approval workflow and daily notifications` |
| Stage 12 | `0ec07cb` | `Add Stage 12 safe raw entry relationships and compatibility tests` |

## Version 4.0 的 29 个阶段（对应 PROJECT_PLAN.txt 第十三节）

状态“已完成”表示已有实现及相应历史验证，不代表后续阶段已获批准。Stage 01–12 及 Stage 13 本次账户模型范围已完成；两层交易字段仍待逐步落地，14–29 的验收内容是未来目标，不是通过结果。详细要求以 `PROJECT_PLAN.txt` 为准；任一阶段明显过大时，先提出细分建议并取得用户同意。

| 阶段 | 范围及验收目标 | 状态 | 实际构建 / 测试结果 |
| --- | --- | --- | --- |
| 01 | 现有 Xcode 项目配置：仅 iPhone、SwiftUI／SwiftData、本地运行 | 已完成（2026-11-01） | 历史 iPhone 模拟器构建成功；生成的应用信息确认 iPhone 和简体中文配置 |
| 02 | 极简中文首页、大型输入区和按钮；Stage 09 再改为保存原文 | 已完成（2026-11-01，原任务已有实现） | 历史构建成功；占位文字、未保存提示及输入保留 UI 测试通过；存在 UI-01 |
| 03 | 账本、账户、设置导航；Stage 10 再加历史记录入口 | 已完成（2026-11-01，原任务已有实现） | 历史构建成功；三个目的地往返及输入保留 UI 测试通过 |
| 04 | SwiftData 正式交易模型、类型、分类、整数分 SGD、可选账户、原始输入保留 | 已完成（2026-11-01） | 历史基线和改动后构建成功；5 项模型／持久化及 2 项 UI 全部通过 |
| 05 | 手动创建交易并持久保存到本地 | 已完成（2026-11-02） | 当时构建成功；13 项单元／持久化与 4 项 UI 最终均通过（1 项 UI 修正后单独重跑） |
| 06 | 原生控件编辑和删除交易 | 已完成（2026-11-02） | 当时构建成功；20 项单元／持久化与 5 项 UI 最终均通过（新增 UI 修正定位后单独重跑） |
| 07 | 按交易日期分组账本及进入交易详情 | 已完成（2026-11-02） | 当时构建成功；26 项单元／持久化与 6 项 UI 一次全部通过，0 失败 |
| 08 | 独立 RawEntry 模型：原文、准确创建时间、状态、关联交易 ID；可编译、可持久化、旧数据不丢 | 已完成（2026-11-02） | 当时构建成功；31 项单元／持久化及 2 项 UI 回归全部通过，含旧 schema 扩展与磁盘重开 |
| 09 | 首页“保存记录”只写 RawEntry，成功清空、失败保留；离线保存、重启保留、防重复点击，不调用 AI、不生成交易 | 已完成（2026-11-02） | 当时构建成功；36 项单元／持久化及 4 项 UI 通过；真实重启后数据核对通过，实际断网待手动验收 |
| 10 | 历史记录入口及未转录／已转录列表，默认未转录；Stage 09 原文、新加坡准确时间及重启保留，无假数据；不做多选删除、AI 或资金计算 | 已完成（2026-11-03） | 当次模拟器构建成功；15 项单元／持久化及 4 项 UI 最终通过，最后一项 UI 在会话中断后单独补跑通过 |
| 11 | 两类原文历史均可多选批量删除，危险操作确认；只删选中 ID，重启保持，不影响正式交易 | 已完成（2026-11-03） | 模拟器构建成功；48 项单元／持久化及 7 项 UI 最终通过（3 项 UI 修正测试定位后补跑）；已有真实原文和账本逐字段摘要不变 |
| 12 | RawEntry 与零/多笔正式交易可靠来源关联、状态和单侧删除安全，兼容未来草稿/批准凭据；不调用 AI、不开发候选流程或新财务模型 | 已完成（2026-11-03） | iPhone 构建成功；58 项单元/持久化及 2 项 UI 通过，含真实旧 schema 升级；已有数据摘要不变；首轮测试编译失败修正后重跑 |
| 13 | SGDAccount 稳定 ID/名称/类型/别名/初始余额；支付方式与两层变动逐步落地；保留旧数据，不做完整核算、不建 RMB 账户 | 账户模型范围完成（2026-11-03）；两层交易结构仅设计 | 构建成功；63 项单元／持久化通过，修正新测试警告后受影响 1 项补跑通过；含 Stage 11／12 升级、精度及重开，真实旧数据摘要不变 |
| 14 | SGD 账户添加／改名／查看和初始余额；复用旧表单选择账户／人民币支付／未指定，必要时展开变动编辑；持久化、旧交易可编辑、人民币不进余额列表 | 未开始 | 未运行 |
| 15 | 普通个人收支与账户变化独立核算；已选 SGD 账户默认同额，未指定／人民币消费无账户扣款但计 actual；编辑、删除、切换方式后余额／个人统计正确 | 未开始 | 未运行 |
| 16 | actual=0 的非个人 SGD 流入／流出、双账户转账、明确余额调整；允许部分承担 actual≠账户变化；守恒且不虚增收支，过大时经批准拆分 | 未开始 | 未运行 |
| 17 | 财务专项测试：普通收支/未指定/人民币/非个人/转账/部分承担、编辑删除、改名重分配/方式切换、溢出/重复余额防护、旧 schema 升级；核算仅接收有效正式交易，候选实际隔离测试留待 22–24/29 | 未开始 | 未运行 |
| 18 | 新加坡自然日日/月汇总、昨日已批准个人支出笔数与总额；人民币/未指定计入，actual=0 和候选排除，零笔/补录修改正确；不排通知 | 未开始 | 未运行 |
| 19 | 年汇总、含端点日期筛选、昨日/未完成判断的统一日期查询；跨日/月/年/设备时区正确，昨日不是过去 24 小时；候选状态待 22–24 接入，无图表/通知 | 未开始 | 未运行 |
| 20 | OpenAI 设置、Keychain、可配置模型 ID、连接测试；Key 不硬编码或记录日志，失败提示明确 | 未开始 | 未运行 |
| 21 | 完整语义/长文多笔候选解析，按原文创建时间解释日期；提供真实账户 ID/名称/类型，唯一银行且明确卡付可匹配，未说明留空、模糊数字不编造；不使用固定关键词触发表，不发布交易 | 未开始 | 未运行 |
| 22 | 用户主动单条/批量转录，候选组本地持久化/来源状态/基本防重、三分区与原文删除安全；重启保留，待补充可保存但不入账，不影响余额/汇总/CSV，无批准发布入口 | 未开始 | 未运行 |
| 23 | 全部候选逐笔编辑日期/类别/描述/actual/账户变化/支付方式，删除错误项、添加遗漏项；用户明确批准整组才一致发布，取消仍待确认，重要歧义解决、首次发布即幂等且不留半组账目 | 未开始 | 未运行 |
| 24 | 主动重试、批量部分失败和候选保存/批准中断恢复；稳定凭据防重复转录/批准/重启重放，保护已编辑候选和成功组，删除后不重建；不在联网恢复后自动处理 | 未开始 | 未运行 |
| 25 | 含端点 UTF-8 CSV，仅已批准有效正式交易，每笔一行保留 actual/支付方式/两账户各自名称与有符号变动及其他规定字段；排除原文/候选，人民币与未指定可辨、非个人 actual=0；正确转义/数值与原生分享兼容 | 未开始 | 未运行 |
| 26 | 导出后默认保留，确认已保存及二次删除确认，按导出交易 ID 快照删账保留原文；取消不删、新增不误删、余额更新，过大时经批准拆分 | 未开始 | 未运行 |
| 27 | 正式账本多选批量删除及二次确认；只删选中交易，原文不受影响，余额与汇总更新 | 未开始 | 未运行 |
| 28 | 可选每日支出本地通知：默认新加坡 08:00、改时/停用/权限、每日最多一次且不提前；昨日未完成优先提醒，否则已批准支出笔数/金额；不保证定点后台重算，必要时通用提醒与应用内实时摘要 | 未开始 | 未运行 |
| 29 | 原文→三分区→语义长文 AI→候选持久化/编辑增删→明确批准→两层核算→昨日汇总/通知→CSV/安全删除端到端回归；幂等/恢复、Stage 01–11 数据迁移、界面及 iPhone 交付，未实测如实记录 | 未开始 | 未运行 |

## Stage 13：SGD 账户数据模型（本次获批范围已完成）

- 日期：2026-11-03（Asia/Singapore）；仅 Stage 13 获批。三份文档完整阅读后核实 Stage 12 提交 `0ec07cb48078318a1544d5c1281fcb7ddf9e8c84`、来源维护／单侧删除实现和历史日志（构建、58 项单元及 2 项 UI 通过）。初始工作区干净。主计划的 Stage 11 状态是修订时快照，实际进度按源码与本文件核实；本次不改主计划需求。
- 新增独立 SwiftData `SGDAccount`：唯一且限制外部修改的 UUID、名称、`bank/cash/transportCard/other` 四种稳定类型、可选别名（空数组表示未设置）、有符号 `Int64 initialBalanceCents`。支持同名／同类型多账户，名称和别名不是关联主键。初始余额默认 0，可表示负余额；不经过 Float／Double，不做算术或余额缓存。
- 币种由模型固定为 SGD，不能配置 RMB 币种；账户类型不含人民币支付或未指定账户，不播种默认／虚拟账户。创建账户本身不创建交易、原文、收入或账户变动；未来变动引用稳定 UUID，改名不改变身份。
- 兼容策略：只向原应用 schema 增加账户实体，保留 `Item`、`LedgerTransaction`、`RawEntry` 的全部持久字段、原数据库位置和本地／CloudKit 关闭配置。无对象关系或级联删除，无重置、替换存储、清空数据、自动账户分配或旧金额回填。由 SwiftData 执行本次可兼容的增量 schema 升级，并以真实旧 schema 磁盘测试验证，不为单一新增实体引入复杂迁移框架。
- 范围界限：按用户本次 SGD 账户数据模型要求及主计划“可逐步落地”，本次完成账户实体和兼容性验证；账户添加／改名／选择界面仍属 Stage 14，余额和收支核算仍属后续获批阶段。`LedgerTransaction` 仍使用旧财务字段，未声称两层交易持久化、旧金额映射或财务验收已完成。

### 后续两层结构设计边界（未实现）

- `paymentMethod` 将作为交易的独立渠道值，区分已管理 SGD 账户、人民币支付和未指定；后两者不是账户。现有可空 `sourceAccountID`／`destinationAccountID` 不因新增账户实体变成必填，不根据名称、文本或任意旧 UUID 编造账户。
- 每笔交易的 `actualAmountCents` 为独立有符号 Int64；账户变动为 0～2 个 `{accountId: UUID, deltaCents: Int64}`，不从变动合计推导 actual。例如部分承担 `actual=-1000`、单账户 `delta=-2000`；转账 `actual=0`、两个账户 `-5000/+5000`。这些是待实施设计示例，本次没有相应持久字段或运行验收。
- 后续获批时，先小范围测试旧个人收支的符号映射和明确 SGD 账户引用；无法可靠推断的旧特殊记录保留原值并标待复核，不能把未知当 0 或自动猜测变动。所有计算仅取已批准有效正式交易，未来候选须单独持久化；账户初始余额不反复累加交易变动，计算使用防溢出的整数算术。

### 本阶段变更文件

- `SimpleLedger/Models/SGDAccount.swift`：SGD 账户及四种账户类型。
- `SimpleLedger/SimpleLedgerApp.swift`：在原容器注册新增实体。
- `SimpleLedgerTests/SGDAccountTests.swift`：4 项创建／多账户／唯一 ID／磁盘重开与精确初始余额测试。
- `SimpleLedgerTests/SGDAccountMigrationTests.swift`：Stage 12 实体集合增量升级、旧记录全字段保留与多次重开测试。
- `SimpleLedgerTests/RawEntryRelationshipMigrationTests.swift`：保持冻结 Stage 11 旧模型，新 schema 加入账户并检查不自动创建账户，覆盖更早版本直接升级。
- `PROGRESS.md`、`AGENTS.md`：实际范围、验证、后续设计、Stage 12 提交及授权状态。项目配置最终不变，主计划未改。

### 本次实际验证与限制

- Xcode 27.2、SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2：`BUILD SUCCEEDED`。首次设备枚举受环境访问限制，取得模拟器服务访问权限后完成构建和测试，没有清空设备或卸载应用。
- **63 项单元／持久化测试（原 58＋新 5）全部通过，0 失败，`TEST SUCCEEDED`。** 新增测试覆盖空库不创建默认账户、创建持久化、两个银行账户及全部四种类型、同名同别名独立 ID、重复 UUID 唯一约束、名称／别名更新后身份不变、多个账户两次重开、0／1／580／负数／`9_007_199_254_740_993`／Int64 两端精确保留。边界值仅验证存储，不表示后续求和可忽略溢出。
- Stage 12 旧实体集合实际写入临时磁盘，再升级新增账户实体，保存银行／现金账户并两次重开；五种旧交易／原文状态的金额、可空及任意账户 UUID、日期、完整原文、错误／复核／结清状态、Stage 12 来源快照、缺失历史引用、Item 全部保持不变。Stage 11 冻结旧字段模型直接升级当前四实体 schema 及关系重开也通过。测试仅清理各自临时目录，不碰用户记录。
- 首轮测试通过但新增 `LegacyRecords` 辅助对象产生 actor 隔离警告；为该测试辅助结构显式添加 `@MainActor` 后，只补跑受影响的 `SGDAccountMigrationTests`：1 项通过、`TEST SUCCEEDED`，新增警告消失。生产代码和已通过测试未再修改。已有 Debug `persistDeletion` 隔离警告及 App Intents 元数据跳过警告保留，不宣称修复历史问题。
- 真实数据核对：测试前／后以只读 SQLite 查询保存旧实体业务列及主键的逐行 SHA-256（排除内部实体编号／版本列，不输出用户内容）。原有 **11 笔交易、9 条原文、0 条 Item 全部摘要不变**；生产库升级后新增账户表存在且为 0 行，无自动账户或交易写入。原数据库被沿用，没有重建或替换。
- 本次未运行 UI、真机、实际断电／磁盘耗尽或账户管理界面验收；应用测试宿主已打开生产容器，但不将其称为全面界面回归。账户初始余额持久化不等于可用余额计算；交易两层字段、支付方式切换和候选隔离尚未落地。历史 UI-01 未在本次复验。
- 日志：`/tmp/SimpleLedger-Stage13-build.log`、`/tmp/SimpleLedger-Stage13-tests.log` 及 `.xcresult`、`/tmp/SimpleLedger-Stage13-migration-recheck.log` 及 `.xcresult`；真实数据摘要 `/tmp/SimpleLedger-Stage13-data-before.json`、`/tmp/SimpleLedger-Stage13-data-after.json`。临时证据可能被系统清理。
- 最终审查：检查全部源码／测试／文档差异及 `git diff --check`；构建工具移除的 `zh-Hans` 原位恢复，项目配置无最终差异。没有改旧 LedgerTransaction／RawEntry 模型、界面或业务操作代码。
- 本地提交说明：`Add Stage 13 SGD account model and compatibility tests`；实际哈希在完成报告给出，后续补齐，不为自引用改写历史、不推送。

### 手动验收 Stage 13

1. 在原 Xcode 项目选择 iPhone 模拟器运行；保留应用及数据库，确认已有账本／历史仍可查看。账户页面仍为占位，新增账户界面未实施。
2. 在测试导航器运行 `SGDAccountTests`、`SGDAccountMigrationTests` 和 `RawEntryRelationshipMigrationTests`，检查多账户／唯一身份／精度／别名／重开及旧数据保留；测试使用独立临时或内存库，不往个人账本插入样本。
3. 可在新账户测试中核对改名及别名持久化后 UUID 不变，旧交易可空账户仍为空，升级不依据历史引用创建虚假账户。
4. 本阶段完成后停止。下一未完成 Stage 14；下一已批准阶段无。后续账户界面、两层迁移与核算须另行获批。

## Stage 12：原文关联、状态安全与未来草稿兼容（已完成）

- 日期：2026-11-03（Asia/Singapore）；用户明确授权仅本阶段。完整阅读三份根目录文件后核对 Stage 11 源码、8 项删除测试、提交 `44182f2` 及历史构建/补跑日志，确认上一阶段已完成。文档中的旧授权是修订时快照；本次明确授权优先，主计划需求不变。
- 开发前风险检查：旧 RawEntry 只有 `[UUID]` 单向引用，交易无原文 ID；删除原文会丢失这条来源边。旧数据可能缺失目标、重复 ID 或多条原文声明同一交易；不能按相同文本推测关系，不能把 `succeeded` 或存在关联视为批准。采用最小增量字段，保留原容器/存储位置/三个实体和现有金额、时间、枚举；不引入对象关系、级联、重建数据库或自动回填所有旧记录。
- `LedgerTransaction` 新增三个可空来源字段：`sourceRawEntryID`、`sourceRawEntryText`、`sourceRawEntryCreatedAt`。旧记录默认空，原 `originalInput` 和财务字段不改；关联后原文删除仍保留稳定来源 ID、全文和准确创建时间。缺可选来源不会让旧手动交易失效或被复制。
- `RawEntryRelationships` 仅连接已持久化的正式交易，按 ID 去重追加、一条原文可关联零/多笔；全批核对存在性和来源冲突后一次保存，失败回滚独立上下文，不提交/回滚其他草稿。重复操作不新建正式交易、不重复改时间；缺失交易拒绝关联，不重建已删除交易。关联更新只维护原文关联及 `updatedAt`，不改变原文 ID、全文、创建时间、处理/错误状态或交易金额/修改时间。
- 查询返回值快照，历史关联明确区分存在/缺失，缺失原文或交易安全返回空结果/来源快照。RawEntry 中保留历史交易 ID；删除交易不删原文、不清除历史 ID 或把来源状态重置为可再次入账。已存完整来源快照优先；旧单向关系仅在唯一明确时解析，不自动改归属。
- 原文删除继续使用 Stage 11 固定 UUID/状态确认快照；在同一个删除上下文中先补齐可确定的旧交易来源快照，再删除选中原文并一次保存。缺失交易安全跳过；来源冲突则整批拒绝并显示中文错误，不删除任何记录。保存失败时来源补写与删除一起回滚；其他原文、正式交易及 Item 不级联删除。
- 未来边界：`RawEntrySourceSnapshot` 为独立值类型，未来持久候选须保存自己的来源/时间快照或明确阻止删除；候选 ID、候选组和批准凭据必须独立于正式交易历史 ID。旧 `succeeded` 与本阶段关系不证明批准；本次没有候选模型、审批凭据、AI、三分区、新账户/金额模型或发布交易流程。最终批准幂等仍由 Stage 23–24 实施，本次只证明关系维护不创建/复活交易。

### 本阶段变更文件

- `SimpleLedger/Models/LedgerTransaction.swift`：可空来源字段与值快照读取。
- `SimpleLedger/Models/RawEntry.swift`：说明历史 ID 和旧状态的安全边界，持久字段保持原样。
- `SimpleLedger/RawEntries/RawEntryRelationships.swift`：关联校验、去重、保存/回滚、安全解析及删除前来源保留。
- `SimpleLedger/RawEntries/RawEntryBatchDeletion.swift`：同一保存内补来源及冲突提示。
- `SimpleLedgerTests/RawEntryRelationshipTests.swift`：9 项关系、磁盘重开、删除、缺失、重复、冲突、回滚及编辑保留测试。
- `SimpleLedgerTests/RawEntryRelationshipMigrationTests.swift`：冻结 Stage 11 旧字段模型，验证真正旧 schema → 新 schema → 关联后重开。
- `SimpleLedgerTests/RawEntryBatchDeletionTests.swift`：原数据保留测试改为互不冲突的来源样本，原有字段保留断言不减；旧双重声明改由新增冲突拒绝测试覆盖。
- `PROGRESS.md`、`AGENTS.md`：同步实际结果、限制、历史提交和授权状态。主计划保持不变。

### 本次实际验证与限制

- 应用构建：现有 Xcode 27.2、SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2，`BUILD SUCCEEDED`。首次设备枚举受环境访问限制，取得模拟器服务访问权限后构建成功；未卸载应用或清空设备。
- 首轮测试构建失败：新增 `#expect` 对 `allSatisfy` 的 key-path 简写展开报缺少 `try`；该轮测试未执行，并伴随构建取消/链接失败。改为普通闭包后重新运行，重跑 `TEST SUCCEEDED`；未把首轮记为测试通过。
- **58 项单元/持久化（原 48 + 新增 9 项关系 + 1 项旧 schema 升级）及 2 项 UI 全部通过，0 失败。** 覆盖一对多、去重/重复调用、磁盘重开、原文/交易独立删除、缺失目标不重建、来源冲突整批拒绝、保存故障回滚与其他上下文隔离、编辑保留来源。冻结 Stage 11 的旧模型实际写临时磁盘，再升级当前模型，逐字段验证五种旧交易/五种原文状态、精确大整数分、时间/账户/元数据和新增字段 nil，关联后再次重开。
- UI 实际运行 `testRawEntryBatchSelectionBothTabsAndLedgerIsolation`（36.457 秒）及 `testRawEntryDeletionFailureKeepsVisibleRecords`（16.346 秒），确认两类多选删除仅处理原文、关联正式交易仍在、失败不删；均使用隔离内存库。未重跑其余 UI，不声称全面界面/真机回归。
- 数据保护：运行测试前只读保存真实库中 9 条原文、11 笔正式交易、0 条 Item 的既有字段摘要；不输出用户原文。升级和删除专项测试使用自己的临时磁盘/内存库。测试后重新定位应用目录，只读比对全部既有字段：9 条原文和 11 笔交易摘要均完全不变，Item 仍为 0；三个新增来源列均为空，没有猜测/回填旧手动交易。
- 限制：来源冲突的旧原文暂不能删除，当前没有关系修复界面；保留数据比猜测来源优先。没有新增可见的关系编辑入口；生产首页仍只存原文，未来候选/批准入口尚未实现。真机、真实断电/磁盘耗尽、最终候选批准与双方均删除后的批准凭据未测试；错误回滚采用注入故障。
- 已有警告：Stage 11 即存在的 Debug `persistDeletion` actor 隔离编译警告本次仍出现（已对比旧日志），App Intents 元数据跳过警告保留。本次所选两项 UI 日志未出现 UI-01，但未覆盖输入场景，不宣称历史警告已解决。
- 日志：`/tmp/SimpleLedger-Stage12-build.log`；首轮 `/tmp/SimpleLedger-Stage12-tests.log` 和 `.xcresult`；重跑 `/tmp/SimpleLedger-Stage12-tests-retry.log` 和 `.xcresult`；数据摘要 `/tmp/SimpleLedger-Stage12-data-before.json`、`/tmp/SimpleLedger-Stage12-data-after.json`。临时证据可能被系统清理。
- 最终审查：检查完整代码/测试差异及 `git diff --check`；构建工具移除的 `zh-Hans` 已原位恢复，项目配置无最终差异，主计划未改。
- 本地提交说明：`Add Stage 12 safe raw entry relationships and compatibility tests`；实际哈希在最终报告给出，后续补齐，不为自引用改写提交，不推送。

### 手动验收 Stage 12

1. 在现有项目选择 iPhone 模拟器运行，确认旧账本和原文历史正常；首页保存原文仍显示尚未入账，历史两类和原有删除确认保持可用。不要卸载或清空数据库。
2. 在测试导航器运行 `RawEntryRelationshipTests` 和 `RawEntryRelationshipMigrationTests`，检查一对多/重新打开、两个删除方向、缺失/重复、冲突/回滚，以及冻结旧模型升级后全部字段保留。
3. 运行 Stage 11 的 `testRawEntryBatchSelectionBothTabsAndLedgerIsolation` 和 `testRawEntryDeletionFailureKeepsVisibleRecords`，使用明确隔离的内存样本核对删除确认、保留正式交易和失败反馈；不要往个人数据库伪造已转录来源。
4. 关联入口尚未对用户开放；来源检查使用上述自动测试，不将候选编辑/批准或财务核算当作已有能力。
5. 本阶段完成后停止；下一未完成 Stage 13，下一已批准阶段无，不能自动继续。

## Stage 11：原文历史多选与批量删除（已完成）

- 完成日期：2026-11-03（Asia/Singapore）；用户明确授权并再次授权恢复 **仅 Stage 11**。先完整阅读三份文档，核对真实 Stage 10 页面、模型、存取代码、测试和历史日志；确认 Stage 10 已完成。初始 `HEAD = a251a02`，已跟踪文件干净，只有用户原有 `PROJECT_PLAN.txt` 未跟踪。主计划的旧状态是修订时快照，其明确以本文件和实际源码确认进度，没有未解决的实质需求冲突。
- 恢复核对：再次检查全部已落盘差异和实际测试结果，保留现有有效实现，没有重建或覆盖项目。首次构建已成功；首轮测试已结束，剩余是修正 UI 测试定位、补跑 3 项新增 UI、只读数据核验、文档与提交。未把首轮整体失败或此前未完成的工作记作成功。
- 两类历史均使用原生 SwiftUI `List` 多选，提供“选择”“取消”、记录总数、“已选 X 条”和零选择禁用的“删除”；选择以 `Set<UUID>` 保存，仅存在于页面内存。切换标签清空选择，离开页面取消选择，刷新时与可见 UUID 取交集。
- 删除前重新读取已持久化数据，建立仅含可见选中 UUID／状态的固定确认快照。原生危险确认显示准确条数、不可撤销，并明确“仅删除原始文字记录，不会删除已生成的账本交易”。取消不写入；确认快照先消费，再进行同步删除，结合服务运行状态和已完成请求 ID 防止快速重复执行。
- `RawEntryBatchDeleter` 复用原容器，独立上下文关闭自动保存。逐个按确认 UUID 查询并预检全批；任何记录消失或状态变化均拒绝整批并提示重新选择。全部通过后仅删除这些 RawEntry，单次显式保存；失败回滚该上下文，显示中文错误，界面重新读取实际持久数据，不假报成功、不回滚其他上下文草稿。
- 成功后退出选择、清空选择并刷新数量和列表；删空显示原有中文空态。现有 RawEntry 关联仅为 UUID 值，无级联关系；不改变模型、存储位置、交易来源流程、账户或财务字段，不增加 AI、网络、转录、入账、CSV 或 Stage 12 工作流。

### 本阶段变更文件

- `SimpleLedger/Features/History/RawEntryHistoryView.swift`：原生多选、计数、确认、错误和刷新。
- `SimpleLedger/RawEntries/RawEntryBatchDeletion.swift`：选择状态、固定确认快照、按 UUID 的原文删除与回滚。
- `SimpleLedger/RawEntries/Stage11UITestSupport.swift`：仅 Debug 的内存测试样本和保存失败注入；同时校验测试参数及内存配置，Release 排除。
- `SimpleLedger/SimpleLedgerApp.swift`：仅增加上述测试开关；默认生产容器、schema、数据库位置及本地存储配置保持不变。
- `SimpleLedgerTests/RawEntryBatchDeletionTests.swift`：新增 8 项删除、选择、磁盘和安全测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：新增 3 项 UI 测试，保留全部既有测试；确认按钮用 `firstMatch` 适配系统重复辅助功能节点。
- `PROGRESS.md`、`AGENTS.md`：实际进度、历史证据、验收和授权状态；AGENTS 仅同步两处已完成阶段／历史能力现状。补齐 Stage 10 提交 `a251a02`。
- 构建工具自动移除的 `project.xcproj` 简体中文支持行已原位补回，项目配置无最终差异；主计划内容和未跟踪状态保持不变，SHA-256 仍为 `f68c6ac517553fc561462a5a715277902fdc272e9b1e91a34edcd7f977f8ae40`。

### 本次实际验证与限制

- 环境：现有 Xcode 27.2、`SimpleLedger` scheme、Debug、iPhone 18 Pro／iOS 27.2。应用构建 `BUILD SUCCEEDED`；首次设备枚举受环境访问限制，取得模拟器服务访问权限后正常运行，没有清空设备或卸载应用。
- **48 项单元／持久化测试全部通过**（原 40＋新增 8），覆盖全部既有模型、金额、手动交易、编辑删除、RawEntry、首页保存和历史读取，以及本次 UUID 选择、取消、固定快照、只删选中、确认后新原文保留、消失／状态变化整批拒绝、失败回滚／重试、防重入／重复确认、磁盘重开。
- 删除磁盘测试确认关联的 2 笔正式交易全部字段不变，包含精确 `9_007_199_254_740_993` 整数分、日期、分类、账户 UUID、原文和处理元数据；未选中 RawEntry 的全部字段及既有 Item 也保留。
- **7 项相关 UI 最终全部通过**：新增 `testRawEntryBatchSelectionBothTabsAndLedgerIsolation`、`testRawEntryDeletionFailureKeepsVisibleRecords`、`testRawEntrySelectedDeletionSurvivesRelaunch`；回归 `testPlaceholderNavigationKeepsInput`、`testRawEntryHistoryEmptyTabsUseIsolatedStore`、`testRawEntrySaveClearsInputAndAllowsNextEntry`、`testWhitespaceCannotBeSaved`。
- 首轮 48 项单元和 4 项既有 UI 通过，但 3 项新 UI 因确认按钮出现父／子重复辅助功能节点而无法唯一定位，整体为 `TEST FAILED`，没有越过确认进行删除。仅修改测试定位为 `firstMatch` 后补跑这 3 项，最终 `TEST SUCCEEDED`、0 失败；没有重复运行已通过且未受影响的测试，没有把首轮说成全套一次通过。
- UI 验证包含两类多选／取消／计数、0 选择禁用、取消确认保留全部、切标签无隐藏选择、仅选中原文消失、未选中保留、已转录账本提示、成功退出及空态、两笔正式交易仍在、注入失败的中文提示与原文保留、正常首页录入后定向删除和进程重启、选择状态不跨重启、既有首页双击防重及精确历史标签保留。
- 已转录样本和失败注入仅使用明确开启的内存库；正常磁盘 UI 通过首页创建唯一标记，只删除本轮明确选择的测试记录。真实磁盘只读核验结果见下面数据核验记录，仅输出条数和字段摘要比对结果，不打印用户原文，不改数据库。
- 真实数据核验：首次 UI 失败发生在确认按钮执行前；在补跑实际删除前，以只读 SQLite 查询保存每行全部持久化字段的 SHA-256。补跑并重启后重新定位测试安装后的应用目录，再比对：原有 8 条 RawEntry、11 笔 LedgerTransaction 全部摘要不变；原文净增加 1 条（本轮首页建 2 条、仅删选中 1 条），正式交易仍为 11 笔，Item 仍为 0 条。失败首轮的测试原文也原样保留，没有清空或批量清理用户存储。证据 `/tmp/SimpleLedger-Stage11-before-deletion.json`、`/tmp/SimpleLedger-Stage11-after-deletion.json`。
- 历史 UI-01（`Invalid frame dimension (negative or non-finite).`）仍在输入相关测试出现，相关测试最终通过；App Intents 元数据跳过及模拟器辅助功能日志警告保留，没有扩展范围修复。无剩余 Stage 11 编译或测试失败。
- 未执行真机、大字体、实际断网或真实磁盘空间耗尽；保存失败是注入错误。Stage 12 关联维护和未来财务核算仍未实现／验证。本次未重跑其余 4 项既有 UI；对应旧交易单元／持久化测试已通过。
- 日志和结果：`/tmp/SimpleLedger-Stage11-build.log`、首轮 `/tmp/SimpleLedger-Stage11-tests.log` 和 `.xcresult`、补跑 `/tmp/SimpleLedger-Stage11-ui-retry.log` 和 `.xcresult`。临时证据可能被系统清理。
- `git diff --check` 通过；本地提交说明：`Add Stage 11 raw entry selection and safe batch deletion`。仅提交上述阶段文件，不混入用户主计划，不推送或改写 Git 历史；实际哈希在最终报告给出，后续文档更新补齐。

### 手动验收 Stage 11

1. 在原项目选择 iPhone 模拟器运行，通过首页保存 3 条易区分的测试原文，打开“历史记录”；确认默认未转录、全文、准确创建时间和记录总数。
2. 点“选择”，确认已选 0 条且删除禁用；选中两条、取消其中一条，核对勾选和计数。点“取消”退出，所有原文应保留。
3. 再选两条、点“删除”，核对确认条数和不可撤销提示；先取消确认，检查原文全部保留。切到“已转录”再切回，选择应清空且不能删除此前隐藏记录。
4. 重新选中两条并确认删除，确认只移除两条、总数更新、退出选择；未选中仍在。结束并重启应用，已删记录不恢复且没有保留选择。
5. 有成功原文时在“已转录”重复操作，确认提示不删账本；随后进入账本核对原交易仍在。当前尚无生产 AI 转录入口，可运行隔离 UI 测试验证成功原文，不直接修改个人数据库伪造状态。
6. 删除当前类别最后一条测试原文后核对空态；另一类别正常。运行失败 UI 和单元测试检查中文错误、原文保留及重试；不要通过清空磁盘制造错误。
7. Stage 11 完成后停止。**下一未完成阶段：Stage 12；下一已批准阶段：无。Stage 12 未获授权、未开始。**

## Stage 10：历史记录入口及列表（已完成）

- 完成日期：2026-11-03（Asia/Singapore）。用户重新明确授权 Stage 10 后，先完整核对三份文档、未提交差异、源码和测试；现有历史实现已齐备，剩余工作是验证、恢复构建工具产生的配置差异、更新文档和提交。未重建文件／项目、未重置或迁移数据库。下一未完成为 Stage 11，下一已批准为“无”。
- 文档需求与 Version 3.0 一致，旧财务模型与未来两层模型的差距是 Stage 13–17 的既定待办，不在本阶段实施。主计划保留原内容及未跟踪状态；`AGENTS.md` 仅同步完成阶段和首页入口现状。
- 首页原 `NavigationStack` 增加“历史记录”及原生时钟图标，输入区和“保存记录”保持原样；账本、账户、设置入口保留。历史显示 RawEntry 原文，账本仍显示正式交易。
- 原生分段控件默认“未转录”：`succeeded` 属于“已转录”；`notTranscribed`、`processing`、`needsReview`、`failed` 全部留在“未转录”，分别显示现有状态的中文含义，不变更状态。提供两类中文空态，不显示 AI 控件。
- 原文使用 `Text(verbatim:)`，保留中文、多行、空白与长文本；列表自动增高并支持文字选择。原创建时间不改写，固定 `Asia/Singapore` 公历显示到毫秒；按创建时间降序，相同时按现有 UUID 字符串升序，行标识使用原 UUID。
- 复用现有容器，独立读取上下文关闭自动保存并排除未提交数据，转为不可变显示快照；进入页面及回到前台重新读取，读取失败可重试本地查询。查看及切换分类不写入、删除或转录，不生成交易，不参与余额或收支计算。

### 本阶段变更文件

- `SimpleLedger/Navigation/AppDestination.swift`、`SimpleLedger/ContentView.swift`：历史入口和现有导航路由。
- `SimpleLedger/Features/History/RawEntryHistoryView.swift`：只读列表、分段选择、空态、状态和刷新。
- `SimpleLedger/RawEntries/RawEntryHistory.swift`：读取快照、状态归类、稳定排序和新加坡时间格式。
- `SimpleLedgerTests/RawEntryHistoryTests.swift`：4 项历史读取／持久化测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：扩展首页保存、历史重启及导航测试，新增隔离历史空态测试；当前共 8 项 UI 测试，本次选取其中 4 项。
- `AGENTS.md`、`PROGRESS.md`：同步已完成状态、验证、限制和授权；保留 Stage 01–09 及中断交接历史。
- 构建自动移除的 `SimpleLedger.xcodeproj/project.xcproj` 中 `zh-Hans` 已原位恢复，项目文件无最终差异。首页保存服务、数据模型、生产容器及旧账本源码无差异。

### 本次实际验证

- 环境：Xcode 27.2（27B52）、现有 `SimpleLedger` scheme、Debug、iPhone 18 Pro／iOS 27.2 模拟器。应用构建 `BUILD SUCCEEDED`，无编译错误；不是沿用 11 月 2 日旧构建。
- 15 项单元／持久化全部通过：`RawEntryHistoryTests` 4 项、`RawEntryRecorderTests` 5 项、`LedgerTests` 6 项。覆盖五种状态且无遗漏／重复、新加坡跨日和毫秒时间、创建时间倒序及同时间稳定排序、200 行中文与 emoji／空白全文、首页保存后重新读取、不提交其他上下文草稿、磁盘重开后状态／创建时间／关联／错误／更新时间不变，以及正式交易数量和金额不变。
- 4 项 UI 最终全部通过：`testManualExpenseIncomeAndRepeatedTapSurviveRelaunch`、`testPlaceholderNavigationKeepsInput`、`testRawEntryHistoryEmptyTabsUseIsolatedStore`、`testRawEntrySaveClearsInputAndAllowsNextEntry`。验证四入口往返保留草稿、两类空态、默认未转录、两条相同多行原文独立保存且首笔双击不重复、切换／离开重开／进程重启后原文与时间状态标签完全一致、无对应账本交易，并回归手动正式收支及重启后账本显示。
- 运行中断说明：首轮日志明确记录 15 项单元和前 3 项 UI 通过，但在最后一项 UI 执行中会话再次中断，未产生整体完成结论。确认原测试进程已不存在后，仅补跑该项，47.455 秒、0 失败，`TEST SUCCEEDED`。没有将未完成运行记为通过，也未重复已通过的测试。
- UI 测试通过正常首页／手动表单生成唯一标记的测试记录，未清空原数据库；成功／中间／失败状态仅在隔离测试容器构造，没有向生产库插入伪造转录记录。历史生产代码无写操作。
- 历史 UI-01（`Invalid frame dimension (negative or non-finite).`）在录入／导航 UI 中仍出现，相关测试通过，未扩展范围修复。App Intents 元数据跳过警告仍存在。没有已知阻塞性编译或测试失败。
- 验证边界：200 行原文数据完整性已由单元测试覆盖，多行 UI 已通过；未单独人工验收超长列表滚动、大字体、真机、实际断网或真实存储读取故障。其余 25 项既有单元与 4 项 UI 本次未重跑；历史结果保留。账户余额和收支汇总尚未实现，本次证明查看不更改正式交易，不声称已测试未来核算。
- 证据：`/tmp/SimpleLedger-Stage10-resumed-build.log`；首轮中断但保留分项结果的 `/tmp/SimpleLedger-Stage10-resumed-tests.log`；最终补跑 `/tmp/SimpleLedger-Stage10-persistence-ui.log`、`/tmp/SimpleLedger-Stage10-persistence-ui.xcresult`。临时证据可能被系统清理，不能将首轮 `.xcresult` 视为已完成结果。
- `git diff --check` 通过；主计划 SHA-256 保持 `f68c6ac517553fc561462a5a715277902fdc272e9b1e91a34edcd7f977f8ae40`。本地提交说明：`Add Stage 10 raw entry history screen and verification`；仅提交上述 8 个阶段相关文件，不混入主计划、不推送、不改写历史；实际哈希在最终报告给出，后续补齐引用。

### 手动验收 Stage 10

1. 在 Xcode 打开现有项目，选择 `SimpleLedger` 和 iPhone 模拟器，按 `⌘R`；保留现有应用和数据库，不卸载。
2. 首页保存多行中文原文，进入右上角“历史记录”；确认默认“未转录”、全文、新加坡创建日期时间和状态。再保存另一条，重新进入时应最新在前。
3. 切换“已转录”及“未转录”，确认不重复、不变更原文或状态；没有成功记录时显示“暂无已转录记录”。成功及其他状态的覆盖可运行 `RawEntryHistoryTests`，不要为演示直接修改个人数据库。
4. 返回首页后重开历史，终止并重启应用再查看，确认原记录仍在；检查“账本”未因保存／查看原文新增交易。未保存的首页草稿在四个导航入口往返后仍保留。
5. 在 Xcode 测试导航器运行上述 3 个单元测试组和 4 项 UI。超长原文可进一步手动滚至末尾检查全文、日期和状态；真机及大字体为未实测范围。
6. Stage 10 完成后停止。**Stage 11 尚未授权，未开始任何多选、批量删除或后续阶段工作。**

## Stage 10 中断交接历史（2026-11-03 恢复现场时，未确认完成）

以下为重新授权开发之前的现场快照；其中“本次”“待恢复”及测试未知均指当时。当前完成状态和后续验证以上节为准，保留此记录以区分中断前后证据。

- 开发日期：2026-11-02；现场恢复记录日期：2026-11-03（Asia/Singapore）。此前仅 Stage 10 获批；使用额度中断后，用户要求安全停止，交接未及时完成。本次仅补记现场，不恢复开发，不将本阶段标记完成。下一未完成仍为 Stage 10，下一已批准开发阶段为“无”，Stage 11 未开始且未获批。
- 规范核对：三份文件采用 Version 3.0，财务规则与 Stage 10 只读范围一致。恢复前本文件仍停留在文档同步任务，遗漏了 Stage 10 已开始的事实，现按实际源码和 Git 修正；主计划中的阶段状态是 11 月 2 日修订时快照，实际进度及当前暂停授权以本文件为准。本次不改主计划或 `AGENTS.md`。
- Git 基线：`HEAD = d2bcf3c69cd2f540fcec2ab9dac3ec8bc53c3cb4`，其前一阶段提交为 `33469bb`（Stage 09）。没有 Stage 10 提交，暂存区为空；所有现有改动保留在工作区。本次不自动提交尚未验收的阶段，不暂存、不推送、不重置或清理。

### 已落盘的实现（源码核实，不等于运行验收通过）

- 在现有 `AppDestination` 增加“历史记录”及 `clock.arrow.circlepath`，由原 `ContentView` 工具栏自动生成入口，并在原 `NavigationStack` 路由至历史页；账本、账户、设置仍保留。首页 `HomeView.swift`、保存服务、原文模型及生产容器相对 HEAD 无改动。
- `RawEntryHistoryView` 使用原生分段控件，默认“未转录”；`succeeded` 进入“已转录”，其余四种状态进入“未转录”，逐条显示未转录／处理中／待复核／已转录／转录失败，不实现状态转换。
- 原文用 `Text(verbatim:)` 完整呈现，支持换行、自动增高及文本选择；创建时间使用固定公历、`Asia/Singapore`、`yyyy-MM-dd HH:mm:ss.SSS` 显示到毫秒，未修改模型中的完整时间。按 `createdAt` 降序、相同时间按 UUID 字符串升序排列。
- 独立只读上下文关闭自动保存、排除未提交数据，并返回不可变展示快照；页面进入和应用回前台时重新加载。两类中文空态与读取失败提示已有代码，“重试读取”仅重新读取本地数据，不是 AI 重试。
- 当前新增生产代码没有插入／保存／删除、转录、来源关联维护、财务计算或网络调用。源码检查不能替代对真实数据、长文本布局、列表切换和重启行为的运行验证。

### 现场文件清单（全部保留）

| 文件 | 恢复时 Git 状态 | 已有内容或差异 |
| --- | --- | --- |
| `SimpleLedger/Navigation/AppDestination.swift` | 已修改、未暂存 | 新增历史目的地和图标 |
| `SimpleLedger/ContentView.swift` | 已修改、未暂存 | 原导航接入历史页 |
| `SimpleLedger/Features/History/RawEntryHistoryView.swift` | 新文件、未跟踪 | 分段列表、原文／时间／状态、空态和只读刷新 |
| `SimpleLedger/RawEntries/RawEntryHistory.swift` | 新文件、未跟踪 | 展示快照、只读查询、筛选、稳定排序及格式化 |
| `SimpleLedgerTests/RawEntryHistoryTests.swift` | 新文件、未跟踪 | 已写入 4 项测试，编译和执行均待验证 |
| `SimpleLedgerUITests/SimpleLedgerUITests.swift` | 已修改、未暂存 | 扩展保存／重启及导航测试，新增历史空态测试；当前共 8 项 UI 测试 |
| `SimpleLedger.xcodeproj/project.xcproj` | 已修改、未暂存 | `supported` 列表移除 `zh-Hans` 一行；中断前构建后已观察到此差异，本次原样保留，未恢复配置 |
| `PROJECT_PLAN.txt` | 原有未跟踪文件 | 用户的 Version 3.0 主计划，不是 Stage 10 新产物；保持内容及状态，不混入提交 |
| `PROGRESS.md` | 本次恢复任务修改 | 补记中断状态、证据、待办及当前授权 |

### 已有构建、测试证据与限制

- 现存 `/tmp/SimpleLedger-Stage10-build.log`（47,057 字节）第 2 行记录现有项目、`SimpleLedger` scheme、Debug、iPhone 18 Pro 模拟器的 `build` 命令；第 150 行为 `BUILD SUCCEEDED`，日志结束时间为 2026-11-02 21:51:53（+08:00）。这是中断前已有结果，**不是本次重新构建**，只涉及应用目标，不包含测试目标。
- 此日志未发现编译错误，保留第 117 行 App Intents 元数据提取跳过警告（未依赖 `AppIntents.framework`）。不能据此声明新测试已经编译，也没有源码摘要快照证明当前全部工作区内容都已验证。
- 新 `RawEntryHistoryTests.swift` 的文件修改时间为 21:52:13，晚于应用构建；4 项测试源码分别覆盖五种状态与稳定排序、新加坡跨日／毫秒、首页长原文保存后刷新且不入账／不提交其他草稿、磁盘重开后的状态与元数据保留。**文件实际已存在，不能误记为尚未编写；没有可核实的编译或运行结果。**
- UI 测试已扩展 `testRawEntrySaveClearsInputAndAllowsNextEntry`（两条相同多行中文、默认筛选、切换／重开／应用重启、账本隔离），扩展 `testPlaceholderNavigationKeepsInput`，新增 `testRawEntryHistoryEmptyTabsUseIsolatedStore`（复用既有内存容器开关）。这些是已写入的断言，不是通过结果。
- 本次检查 `/tmp/SimpleLedger-Stage10*` 只找到上述构建日志；当前该项目 DerivedData 的 `Logs/Test` 无可用测试结果。未找到 Stage 10 的测试日志或 `.xcresult`，因此没有已确认通过或失败的 Stage 10 测试；不能把缺少日志说成“测试通过”，也不据此推断未知执行历史。
- 最近可核实测试仍为 Stage 09：现存测试日志记录 36 项单元／持久化与 4 项 UI 通过，保存服务单独重跑 5 项通过；只作原阶段历史证据。Stage 10 的单元／UI、真实历史数据读取、进程重启、四入口布局、长文本／大字体和真机验收均未完成确认。
- 当前没有已知的 Stage 10 编译失败记录，测试目标是否可编译仍未知。历史 UI-01 布局警告继续保留，本阶段未验证是否再现或修复。账户余额／汇总尚未实现，不能声称已做余额核算测试。
- 本次只读检查 Git 差异与现存文件，`git diff --check` 通过；恢复前后对项目文件内容摘要做核对，仅本文件发生变化。未启动应用、运行新构建／测试、访问或改动用户数据库。

### 明确授权恢复 Stage 10 后的下一步（本次不执行）

1. 重新完整阅读三份文件及本节，核对 Git 工作区和全部未跟踪文件；保留现有实现、测试及用户主计划，不从头重写、不擦库。只有用户另行明确授权，才能恢复 Stage 10。
2. 审查当前七个代码／测试／配置改动，特别核对 `project.xcproj` 的 `zh-Hans` 缺失；在恢复授权范围内处理构建工具造成的配置差异，保留有效简体中文配置，不整文件覆盖其他工作。
3. 编译并运行现有 4 项 `RawEntryHistoryTests`；如失败，先记录真实错误再修复本阶段问题。验证五种状态、精确时间、相同时间排序、全文、只读切换、磁盘重开及正式交易不变。
4. 运行 3 项新增／扩展的历史 UI 测试，并做与改动相称的 `RawEntryRecorderTests`、账本单元及手动收支／导航回归；核对真实首页保存→历史显示→切换→离开重开→终止重启。不要在生产库插入伪造成功／中间状态，相关测试用隔离存储。
5. 在 iPhone 模拟器检查四个导航入口、中文多行／长文本可完整滚动、两类空态、返回草稿保留和账本独立；记录未实测范围。继续保留无多选删除、无 AI、无财务模型改造的 Stage 10 边界。
6. 按当前最终代码完成必要构建和测试，记录结果、问题及验收证据；只有证据足够才标 Stage 10 完成、将下一未完成改为 Stage 11。届时按规则提交本阶段相关文件；Stage 11 仍须另行批准。

## Stage 09：首页只保存原始文字

- 日期：2026-11-02（Asia/Singapore）；仅 Stage 09 获批，已完成并停止。下一未完成阶段 Stage 10，下一已批准阶段“无”。
- 前置核查：重新完整阅读三份文件并核对当前源码／测试；Stage 01–08 与记录一致，Stage 09 尚未实现。初始 `HEAD = 02e1472`，已跟踪文件干净，仅原有 `PROJECT_PLAN.txt` 未跟踪；保留其内容和状态。
- 首页主按钮改为“保存记录”，移除旧“尚未开放”行为。空或全空白时禁用保存，服务层也拒绝空白；有效文字保留首尾空白与换行，使用实际保存操作当时的完整 `Date.now` 创建 RawEntry，状态为未转录。
- 新增 `RawEntryRecorder` 管理首页草稿和本地写入；复用原容器，创建独立上下文、关闭自动保存、显式保存成功后才清空输入，并提示“原文已保存到本机，尚未入账。”。失败回滚该上下文，保留原文并提示“保存失败，输入内容已保留，请重试。”，可主动重试。
- 同步主线程写入与处理中保护防重入，成功后立即清空并禁用按钮，避免排队的快速点击重复写入。用户可继续输入相同或不同文字并独立保存；不按内容去重。修改输入会清除上次成功提示。
- 保存路径只插入 RawEntry，无网络调用、AI、正式交易或账户写入；原首页导航、手动记账和账本功能保留。仅补齐两个预览容器的 RawEntry 注册，没有修改生产 schema、存储位置或数据模型。
- 未实现历史页面、来源关联维护、AI 转录、账户模型或余额计算。“已保存记录”原入口仍展示正式账本，原文查看入口属于 Stage 10。

### 变更文件

- `SimpleLedger/RawEntries/RawEntryRecorder.swift`：草稿状态、空白校验、本地保存、失败回滚及连续提交保护。
- `SimpleLedger/Features/Home/HomeView.swift`：保存按钮、草稿绑定、成功／错误提示及预览容器。
- `SimpleLedger/ContentView.swift`：预览容器加入 RawEntry。
- `SimpleLedgerTests/RawEntryRecorderTests.swift`：5 项保存服务测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：替换旧未开放提示测试，新增空白拒绝测试，保留其他回归；当前共 7 项 UI 测试。
- `PROGRESS.md`：本阶段实际验证与交接，补齐 Stage 08 提交引用。

### 本次验证与边界

- Xcode 27.2，Debug，`SimpleLedger` scheme，iPhone 18 Pro 模拟器，iOS 27.2。本次 `BUILD SUCCEEDED`、`TEST SUCCEEDED`；36 项单元／持久化（原 31＋新 5）及 4 项 UI 全部通过，0 失败。
- 首轮通过后修正新增测试中 `#require` 的可选值类型推断警告，仅重跑受影响的 `RawEntryRecorderTests`，5 项全部通过、该警告消失。应用代码未再修改；未重复运行不受影响的 UI 测试。
- 新增单元测试验证保存前／保存中不清空、保存后才清空、真实当前时间范围、完整原文和默认状态、空白拒绝、连续／重入提交防重、再次输入相同文本产生独立记录、注入失败回滚／保留草稿／重试、不影响其他上下文、磁盘重开及旧交易金额／账户 ID／条数不变。
- 4 项 UI 为首页连续保存（第一笔双击）、空白拒绝、首页导航保留草稿、手动表单校验。首页保存测试两次独立输入相同唯一标记，确认清空和成功提示、按钮禁用、无对应交易，并终止／重开应用。
- 测试前后只读查询模拟器真实磁盘库：相同测试原文恰好 2 条且 UUID 不同，均未转录；创建时间分别为 `2026-11-02T16:58:36.055689+08:00`、`2026-11-02T16:58:41.453480+08:00`。旧账本仍为 9 笔，全部持久化字段的 SHA-256 摘要相同。只读核查未改数据库；保留这两条 UI 测试原文，没有清空任何用户数据。
- 离线实现检查：保存服务无网络依赖，生产容器关闭 CloudKit，只执行本地 SwiftData 操作；本次未实际关闭模拟器／主机网络或进行真机飞行模式测试，需按下方步骤手动验收。不能把“无网络调用”误记为已执行实际断网测试。
- 账户模型和余额尚未实现，无法直接验证余额显示；本次证明未创建／修改正式交易及账户引用，不宣称已完成账户余额核算测试。故障由保存前注入错误模拟，未制造真实磁盘空间耗尽。
- 未重跑其余 3 项 UI（手动收支保存、编辑／删除、隔离空账本），相关单元测试本次全部通过；未做真机验收。UI-01 布局警告仍出现，相关 UI 通过；App Intents 元数据跳过警告仍存在，没有扩展范围修复。
- `git diff --check` 通过；构建自动移除的 `zh-Hans` 声明已恢复，Xcode 项目无最终差异。
- 证据：`/tmp/SimpleLedger-Stage09-build.log`、`/tmp/SimpleLedger-Stage09-tests.log`、`/tmp/SimpleLedger-Stage09-tests.xcresult`、`/tmp/SimpleLedger-Stage09-baseline.json`、`/tmp/SimpleLedger-Stage09-disk-verification.json`。
- 测试警告修正后的验证：`/tmp/SimpleLedger-Stage09-recorder-tests.log`、`/tmp/SimpleLedger-Stage09-recorder-tests.xcresult`。
- 本地提交说明：`Add Stage 09 local raw entry saving from home`；仅提交本阶段六个文件，保留原有未跟踪主计划，不推送。实际哈希见完成报告，后续文档更新补齐。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO -only-testing:SimpleLedgerTests -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testRawEntrySaveClearsInputAndAllowsNextEntry -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testWhitespaceCannotBeSaved -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testPlaceholderNavigationKeepsInput -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testManualValidationKeepsEnteredData test
```

### 手动验收 Stage 09

1. 运行现有项目，首页输入“今天中午吃蛋包饭花了5块8”，点击“保存记录”；确认成功提示明确为原文保存、尚未入账，输入框清空。检查账本原记录未变化。
2. 再输入并保存一条（可与前文相同），快速双击保存；确认没有错误、保存后按钮禁用。输入空格／换行时应禁用保存。
3. 在真机关闭 Wi-Fi／蜂窝网络或启用飞行模式，再保存一条；应正常成功。结束并重开应用，不要卸载或清空数据。原文历史界面尚未实现，持久化与精确条数可通过 Xcode 的 `RawEntryRecorderTests` 及上述磁盘验证证据核对。
4. 在 Xcode 运行 `failedSaveRollsBackKeepsDraftAndRetriesWithoutTouchingOtherContext` 验证故障保留与重试；运行全部 `RawEntryRecorderTests` 验证保存时序、防重和重开。
5. 下一阶段为 **Stage 10（历史记录入口及列表）**，尚未获批，不自动开始。

## Stage 08：独立 RawEntry 数据模型

- 日期：2026-11-02（Asia/Singapore）；本次仅授权 Stage 08，已完成并停止。下一未完成阶段为 Stage 09，下一已批准阶段为“无”。
- 前置核查：完整阅读三份根目录文件，核对实际源码、相关测试及提交；Stage 01–07 与进度一致，Stage 08 尚未实现。初始 `HEAD = ec2590e`，已跟踪文件干净，仅用户原有 `PROJECT_PLAN.txt` 未跟踪。
- 新增独立 SwiftData `RawEntry`：唯一 UUID、完整原文、完整创建时间戳、处理状态、关联交易 UUID 数组、可选错误信息、更新时间。默认未转录、空关联、无错误，更新时间默认等于创建时间。
- `id`、`originalText`、`createdAt` 限制外部修改；创建时间不归零到自然日，也不随处理元数据更新。未来相对日期解析仍须以该时间和 `Asia/Singapore` 为依据。
- 独立稳定 Codable 状态覆盖 `notTranscribed`、`processing`、`needsReview`、`succeeded`、`failed`，分别对应未转录、处理中、待复核、成功、失败。后续写入流程须同步维护 `updatedAt`；本阶段只建模，不实现状态机或转录服务。
- 关联采用 `[UUID]` 值，能够保存一对多交易 ID，不引入对象关系或级联删除；实际来源关联维护与单侧删除工作流属于 Stage 12。唯一 ID 约束不代表 Stage 09／24 的完整重复操作防护已经完成。
- 在原应用 schema 中加入 RawEntry，保留 `Item`、`LedgerTransaction`、原数据库位置、Debug 空状态内存开关及 `cloudKitDatabase: .none`；没有重建项目、重置数据库、改动旧交易字段或添加示例数据。
- 首页仍为“记一笔”及尚未保存提示；无新增可见页面、AI 调用、交易创建或财务计算。

### 变更文件

- `SimpleLedger/Models/RawEntry.swift`：独立原文模型及五种处理状态。
- `SimpleLedger/SimpleLedgerApp.swift`：在原容器 schema 注册 RawEntry。
- `SimpleLedgerTests/RawEntryTests.swift`：5 项模型／持久化／旧数据兼容测试。
- `PROGRESS.md`：本阶段证据、验收、限制及授权状态，补齐文档切换提交引用。

### 本次验证

- Xcode 27.2（27B52），Debug，`SimpleLedger` scheme，iPhone 18 Pro 模拟器，iOS 27.2。
- 本次应用构建 `BUILD SUCCEEDED`；测试 `TEST SUCCEEDED`，31 项单元／持久化测试（原 26 项＋新增 5 项）及 2 项现有首页／导航 UI 测试全部通过，0 失败，不是沿用历史结果。
- 新测试确认：原文空白、换行与中文／emoji 完整保存；含小数秒创建时间不归零；默认字段正确；五种状态、多个关联 UUID、错误及更新时间磁盘重开后保留；修改状态／错误／关联／更新时间不改变 ID、原文或创建时间；唯一 ID 约束生效；单独保存 RawEntry 不生成交易。
- 旧数据兼容测试先以 Stage 07 的 `[Item, LedgerTransaction]` schema 写入临时磁盘，再用含 RawEntry 的 schema 打开，逐字段检查旧交易和 Item（含 `9_007_199_254_740_993` 整数分）；新增原文并修改旧交易后再次重开，确认两者共存、旧交易仍可用。测试只清理自己创建的临时目录，不清空用户存储。
- 原有 26 项单元／持久化回归及首页未保存提示、输入保留、账本／账户／设置往返通过。应用正常启动也验证了生产容器配置可创建；未声称逐条审计用户真实数据库。
- 初次只读模拟器枚举因环境权限无法连接 CoreSimulator；获准访问后成功列出设备并完成构建和测试，没有未完成的构建／测试命令。历史 UI-01 再次出现（测试日志第 291、387 行），两项 UI 均通过；没有扩展范围修复布局。App Intents 元数据跳过警告仍存在。
- `git diff --check` 通过；构建工具自动移除的 `zh-Hans` 支持声明已恢复，Xcode 项目、首页和旧交易模型无最终差异。
- 本次未运行其余 4 项 UI 测试、真机验收或 RawEntry 的跨进程应用录入／重启流程；原文当前仅通过测试创建，磁盘关闭／重开已验证，首页录入属于 Stage 09。
- 日志：`/tmp/SimpleLedger-Stage08-build.log`、`/tmp/SimpleLedger-Stage08-tests.log`；测试结果：`/tmp/SimpleLedger-Stage08-tests.xcresult`。
- 本地提交说明：`Add Stage 08 independent RawEntry model and persistence tests`。仅提交上述四个文件；原有未跟踪主计划不混入提交，不推送、不改写历史；实际哈希在完成报告给出，后续文档更新补齐。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO -only-testing:SimpleLedgerTests -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testSubmissionShowsNoticeAndKeepsInput -only-testing:SimpleLedgerUITests/SimpleLedgerUITests/testPlaceholderNavigationKeepsInput test
```

### 手动验收 Stage 08

1. 在现有 Xcode 项目选择 `SimpleLedger` 和 iPhone 模拟器，运行应用；确认首页仍为“记一笔”，输入后仍提示本次尚未保存，账本现有交易可查看。不要卸载应用或清空数据库。
2. 在 Xcode 测试导航器运行 `RawEntryTests` 的 5 项测试；查看默认字段、五种状态、完整时间戳和元数据更新后的磁盘重开验证结果。本阶段没有 RawEntry 的界面录入／查看入口。
3. 重点运行 `addingRawEntryToExistingStorePreservesTransactionAndItem`，确认旧 schema → 新 schema → 再次重开的测试通过；该测试使用临时数据库，不需要改动个人账本。
4. 可运行上述回归命令检查已有交易测试和首页／导航。真机及其他 UI 场景尚未在本阶段验证。
5. 下一阶段为 **Stage 09（首页“保存记录”仅保存原文）**；尚未获批，必须等待明确批准。

## 2026-11-02：新版计划文档切换（非开发阶段）

- 授权与变更：只修改 `AGENTS.md`、`PROGRESS.md`，强制会话开始时阅读三份文件，统一 28 阶段路线图、手动 AI、原文时间基准、CSV 及可选确认删除等要求。没有启动 Stage 08 或修改任何 Swift、测试、项目配置、数据库及用户主计划。
- 初始 Git 状态：`HEAD = a44132b`，已跟踪文件干净；仅用户新建的 `PROJECT_PLAN.txt` 未跟踪。本次不将该文件纳入提交，保持其内容与未跟踪状态，避免超出仅两份文件的范围。**交接限制：仅克隆／检出 Git 不能取得这份尚未跟踪的主计划，后续会话需确认根目录三份文件实际存在。**
- 只读核查：完整阅读三份文件、项目结构、相关源码／测试、提交历史及本机历史日志；原 Stage 01–07 的实现与记录相符。Stage 07 历史日志确认构建成功、26 项单元／持久化及 6 项 UI 通过；Stage 05／06 的失败与重跑过程保留，没有改写为一次全套通过。
- 本次验证：新版表逐项覆盖 Stage 01–28，仅 01–07 完成；08–28 均未开始；下一已批准阶段为“无”。检查旧阶段引用和三份文档一致性，运行 `git diff --check`，比较受保护文件内容摘要，确保主计划、源码、测试和 Xcode 配置不变。**没有重新运行应用构建、单元／UI 测试或真机验收，所有应用通过结果均为历史记录。**
- 差异处理：旧 Stage 08 账户管理改定位为新版 13–14，旧离线 Stage 18 对应新版 08–09，AI 改为 20–24，导出改为 CSV 25–26，交付改为 28。历史验收中的旧首页与金额显示是当时事实，不是要求回退当前界面。
- 已知问题：保留 UI-01、未完成真机验收及最低 iOS 27.2 等限制，详见下方；当前首页未保存原文是 Stage 09 的待实现项，未误记完成。三份文件现行要求一致，源码与最终目标之间的差距按未开始阶段明确记录。
- 文档验收：确认三份文件职责、28 行阶段顺序、7 个完成状态、历史测试失败／重跑与限制、下一未完成 Stage 08 RawEntry 及无批准状态；核对本次差异仅两份 Markdown，主计划内容不变。
- 本地文档提交说明：`Align project guidance and progress with 28-stage master plan`；实际哈希在完成报告给出，也可通过 `git log --oneline -- AGENTS.md PROGRESS.md` 查找此提交。不推送、不改写已有历史。
- 完成后停止；Stage 08 必须等待用户明确批准。

## 历史开发记录阅读说明

下列 Stage 01–07 的实现、失败／重跑、日志路径和手动验收记录按当时事实保留；“本次验证”是历史阶段验证。早期验收中的旧页面、金额格式及“下一阶段”不覆盖当前实现和授权。所有现行后续范围均已映射至 Version 4.0 的 29 阶段。

## Stage 07：按日期分组账本与交易详情

- 日期：2026-11-02（Asia/Singapore）；本次仅授权 Stage 07，已完成并停止，等待下一阶段明确批准。
- 首页原“账本”图标进入正式账本；“账户”和“设置”继续保持原目的地。首页“已保存记录”快捷入口复用同一个账本组件，没有第二份列表或存储逻辑。
- 使用原 SwiftData 模型及容器读取全部已持久保存的记录，按 `Asia/Singapore` 公历日期分组，日期倒序显示中文标题。同一天按创建时间倒序排列，时间相同时按 UUID 排序，结果稳定；界面不显示精确交易时间。
- 紧凑行显示描述、分类、类型文字及两位小数金额。个人支出为 `-S$5.80`，个人收入为 `+S$12.50`，区别不依赖颜色；非本人付款、内部转账使用独立类型文字和无收支正负号的金额，余额调整按其有符号差额显示。
- 行宽不足时采用上下排列，金额必要时缩放以显示完整小数位；金额格式仍使用整数分，不进行浮点货币运算或收支汇总。
- 点击个人收支记录时按稳定 UUID 重新查询已保存字段，再打开 Stage 06 的现有编辑表单。关闭编辑／删除表单、进入账本或应用返回前台时重新读取，日期修改后重新归入对应日期组，不复制交易或编辑表单。尚未支持手动编辑的其他交易类型保持只读显示。
- 无记录时显示“还没有记账记录”和“添加第一笔交易后，就能在这里查看。”，没有示例数据或生产数据库初始化交易。
- 当前模型只有可选账户 UUID，没有账户模型或账户名称来源，因此暂不显示账户名称；保留原引用，当时计划在旧 Stage 08 接入账户名称，现对应新版 Stage 13–14。没有伪造名称、展示内部 UUID 或提前创建账户。
- 新增模型内的只读查询描述以访问已有存储日期字段，不改变持久化字段或数据库结构。Debug 的空状态 UI 测试启动参数仅启用原 schema 的内存容器，不读取、清空或写入用户磁盘数据库；Release 不启用该选项。
- 未实现账户管理、余额、财务汇总、日期范围筛选、AI、离线队列、导出、图表或同步。

### 变更文件

- `SimpleLedger/Features/Ledger/LedgerView.swift`：正式分组账本、紧凑行、空状态、错误重试和现有编辑入口。
- `SimpleLedger/Transactions/LedgerPresentation.swift`：日期分组与稳定排序、中文日期、类型与精确金额格式、按 ID 重新读取草稿。
- `SimpleLedger/Models/LedgerTransaction.swift`：仅查询已保存数据、按存储日期及创建时间排序的描述。
- `SimpleLedger/ContentView.swift`：账本图标路由至正式账本。
- `SimpleLedger/Features/Transactions/SavedTransactionsView.swift`：快捷入口改为共用账本的薄包装。
- `SimpleLedger/SimpleLedgerApp.swift`：仅 Debug 空状态 UI 测试的内存存储开关，默认仍使用原本地数据库。
- `SimpleLedgerTests/LedgerTests.swift`：6 项日期分组、排序、金额类型、持久查询、稳定 ID 与改日期／删除后磁盘重开测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：适配正式账本及 S$ 金额，新增隔离空状态验证，保留原录入、编辑、删除、导航和重启场景。
- `PROGRESS.md`：本阶段实现、验证、已知边界及验收步骤。

### 本次验证

- Xcode 27.2，Debug，`SimpleLedger` scheme，iPhone 18 Pro 模拟器，iOS 27.2。
- 本次应用构建 `BUILD SUCCEEDED`，日志 `/tmp/SimpleLedger-Stage07-build.log`；不是沿用历史结果。
- 本次 `TEST SUCCEEDED`：26 项单元／持久化测试（原 20 项＋新 6 项）及 6 项 UI 测试（原 5 项适配＋新 1 项）一次全部通过，0 失败。日志 `/tmp/SimpleLedger-Stage07-tests.log`，结果 `/tmp/SimpleLedger-Stage07-tests.xcresult`。测试构建也包含本阶段最后的自适应行布局改动。
- 已验证：新加坡午夜边界、中文日期与倒序分组、同日稳定顺序、各类型金额符号与 Int64 边界、排除未保存记录、稳定 ID 读取最新字段、修改日期后移动分组、删除和磁盘重开、账本图标导航、实际支出／收入及重启保留、现有编辑删除刷新、隔离空状态和首页／其他导航回归。
- 原生日期选择器的直接操作、多日期界面视觉检查、大字体／极长金额视觉和真机尚待下列手动验收；不把单元分组测试表述为已执行这些手动步骤。本次仍出现历史 UI-01，未扩大范围修复。
- `git diff --check` 通过；构建工具自动移除的简体中文支持声明已恢复，Xcode 项目配置没有最终差异。
- 本阶段本地提交说明为 `Add Stage 07 grouped ledger and transaction access`，不自动推送。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO test
```

### 手动验收 Stage 07

1. Xcode 打开现有项目，选择 `SimpleLedger` 和 iPhone 模拟器，按 `⌘R`；通过“手动记账”创建今天的支出 `5.80`、收入 `12.50`，再用日期选择器创建昨天的一笔记录。
2. 点击首页“账本”图标，确认中文日期由新到旧排列，今天的记录位于同组；支出显示 `-S$5.80`、收入显示 `+S$12.50`，类型和分类清晰，较早日期可滚动查看。
3. 点击其中一笔，核对已保存字段；修改描述或金额并保存，确认账本立即更新且没有重复记录。
4. 再次编辑，将日期移到其他日期，保存后确认进入正确日期组、原组不残留该笔；结束应用再打开，确认修改保留。
5. 从编辑页删除一笔并确认，检查账本移除该笔且其他记录保留；重启确认不恢复。
6. 在 Xcode 测试导航器运行 `testLedgerEmptyStateUsesIsolatedStore`，确认指定空状态文案。该测试使用内存容器，不需要删除现有数据；不要为了验收清空用户账本。
7. 检查首页输入和“记一笔”的未保存提示、账户与设置往返正常；按 `⌘U` 运行测试。可额外使用较大动态字体和长金额检查行内容是否完整。
8. 当时下一阶段为旧 **Stage 08（账户管理）**，未获批且未实施；新版下一阶段已改为 **Stage 08（独立 RawEntry 模型）**，仍未获批，不自动开始。

## Stage 06：交易编辑与删除

- 日期：2026-11-02（Asia/Singapore）；本次授权仅 Stage 06，已完成并停止，等待下一阶段明确批准。
- 点击“已保存记录”中的个人支出或个人收入，打开“编辑记录”。新增和编辑复用同一原生表单，可修改新加坡日期、类型、SGD 金额、分类、描述、商户或地点及备注；切换收支类型时重置为对应类型的分类选项。
- 编辑使用值类型草稿，取消或关闭编辑页不会改动持久记录。金额继续复用 Stage 05 的整数分解析及两位小数显示，拒绝零、负数、非法格式、超过两位小数和溢出，不使用浮点数处理金额。
- “保存修改”按原 UUID 查找并更新现有记录，保留交易 ID、创建时间、完整原始输入、可选账户引用、AI／复核／结算状态，只改动允许编辑的字段和修改时间。找不到原记录时提示错误，不重新创建记录。
- 新增独立 `TransactionEditor` 服务，复用原有 `ModelContainer`，写入上下文关闭自动保存，明确保存成功后才关闭表单；失败时回滚、显示中文错误并保留草稿供重试。同一编辑会话通过运行／完成状态防止重复操作。
- 编辑页提供“删除记录”，先显示“删除这条记录？”及“删除后无法恢复。”确认框；取消不会删除。确认后仅删除该 UUID 对应的记录并持久保存，失败时回滚并显示中文错误。
- 编辑或删除后关闭表单，列表重新从本地数据库读取。移除原最近 10 笔限制，让较早保存的交易也能访问；仍是简单、未分组的记录列表，没有搜索、日期分组、详情布局、筛选或统计等 Stage 07 功能。
- 非本人付款、内部转账、余额调整仍不开放编辑，已有模型字段全部保留。未修改交易模型、现有容器或 Xcode 项目配置，未加入账户计算、AI、导出、同步等后续功能；首页及原导航保持不变。

### 变更文件

- `SimpleLedger/Features/Transactions/ManualTransactionView.swift`：复用新增／编辑表单、保存修改、删除确认和中文失败提示。
- `SimpleLedger/Features/Transactions/SavedTransactionsView.swift`：个人收支记录编辑入口、值快照选择、关闭编辑后刷新及访问全部已保存记录。
- `SimpleLedger/Transactions/ManualTransactionSaver.swift`：共用字段验证、从现有记录生成草稿、仅应用可编辑字段。
- `SimpleLedger/Transactions/TransactionEditor.swift`：按 ID 更新／删除、修改时间、失败回滚及重复操作保护。
- `SimpleLedgerTests/TransactionEditingTests.swift`：7 项编辑、元数据保留、非法修改、失败重试、定向删除及磁盘重开测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：保留原 4 项测试，新增编辑、收支切换、删除确认和重启验证。
- `PROGRESS.md`：本阶段实现、验证、验收方法和授权状态；补齐 Stage 05 提交信息，修正其测试记录中遗留的待完成表述。

### 本次验证

- Xcode 27.2，`SimpleLedger` scheme，Debug，iPhone 18 Pro 模拟器，iOS 27.2。
- 本次应用构建为 `BUILD SUCCEEDED`，见 `/tmp/SimpleLedger-Stage06-build.log`；不是沿用 Stage 05 历史结果。
- 完整测试运行中，20 项单元／持久化测试（原 13 项＋新 7 项）和原有 4 项 UI 测试通过。新增编辑／删除 UI 测试首次因系统对确认按钮提供重复可访问性节点而未能定位；修正后第一次重跑发现弹出框省略独立取消按钮，随后依据测试导出的界面层级适配系统框外关闭区域。最终单独重跑为 `TEST SUCCEEDED`，1 项、0 失败（67.891 秒）。20 项单元／持久化与全部 5 项 UI 最终均有通过记录，不将前两次 `TEST FAILED` 记为通过。
- 已验证：580 分编辑为 850 分且 ID／记录数不变、分类和日期等字段保存、收支类型切换的分类校验、修改时间更新、原始输入与账户／状态保留、非法金额不改动原记录、重复操作不新增记录、模拟写入失败回滚后重试、仅删除指定记录、磁盘重开与应用终止重启后编辑和删除仍生效、首页及导航回归。
- 写入失败通过注入错误测试；不将此等同于真实磁盘空间耗尽或真机异常验证。本阶段未做真机验收或全面回归；本次再次出现历史 UI-01 布局警告，未宣称修复。
- `git diff --check` 通过。Xcode 构建自动移除的简体中文支持声明已恢复，项目配置、首页、原导航、模型与容器没有最终差异。
- 本阶段本地提交说明为 `Add Stage 06 transaction editing and deletion`，不自动推送。
- 本次证据：`/tmp/SimpleLedger-Stage06-build.log`、`/tmp/SimpleLedger-Stage06-tests.log` 和同名 `.xcresult`、`/tmp/SimpleLedger-Stage06-edit-delete.log` 和同名 `.xcresult`、`/tmp/SimpleLedger-Stage06-edit-delete-final.log` 和同名 `.xcresult`。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO test
```

### 手动验收 Stage 06

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 通过“手动记账”创建 `5.80` SGD 支出，描述填写“编辑验证”。打开“已保存记录”并点击该笔，确认原有金额、日期和分类已填入。
3. 修改金额为 `8.50`、分类为“交通”，修改日期、商户或地点和备注后点击“保存修改”；确认返回列表，只有一条该记录，金额显示 `SGD 8.50`。运行 `editingUpdatesOnlyEditableFieldsWithoutDuplicating` 核对整数分由 580 改为 850、ID 保留、修改时间更新及其他元数据未丢失。
4. 再次编辑，切换“个人收入”，确认分类菜单仅包含规定的四项收入分类，选择“兼职收入”并保存。结束应用进程后从图标重新打开，确认金额、类型和分类仍正确。
5. 尝试把金额改为 `0`、`-5`、`5.801`、非法字符或超范围金额，以及清空描述；确认提示错误、编辑草稿保留，关闭编辑后原记录未被改动。也可改动有效字段后点击“取消”，确认不保存。
6. 点击“删除记录”，先取消确认（系统若显示弹出框，可轻点框外关闭），确认记录仍在；再次点击并确认删除，确认列表立即移除该笔，其他记录保留。
7. 结束应用进程并重新打开，确认已删除记录不再出现。不要卸载应用或清除模拟器数据；按 `⌘U` 运行测试。
8. 回首页输入中文句子并点击“记一笔”，确认仍提示本次输入未保存；检查账本、账户、设置仍能往返并保留首页输入。
9. 下一阶段为 **Stage 07（按日期分组的账本列表与交易详情）**；尚未获批，不自动开始。

## Stage 05：手动创建交易与本地保存

- 日期：2026-11-02（Asia/Singapore）；本次授权仅 Stage 05，已完成并停止，等待下一阶段明确批准。
- 首页新增“手动记账”和“已保存记录”入口，保留大型自然语言输入区、指定占位文字、“记一笔”未保存提示及账本、账户、设置导航。
- 原生 SwiftUI 表单支持日期、个人支出／个人收入、SGD 金额、单层固定分类、必填描述、可选商户或地点和备注。分类随类型切换；日期默认新加坡当天，选择和显示均使用 `Asia/Singapore` 日历与时区。
- 金额直接由十进制文本转换为 `Int64` 分，不使用 `Float` 或 `Double`。接受 `5`、`5.8`、`5.80`、`12.50` 等正数；拒绝零、负数、非法格式、超过两位小数及整数溢出；已保存金额统一显示两位小数。允许的最高金额为 `92233720368547758.07` SGD（`Int64.max` 分）。
- 复用 Stage 04 的 `LedgerTransaction` 和应用现有 `ModelContainer`。独立写入上下文关闭自动保存，显式保存成功后显示成功提示并关闭表单；保存失败回滚该上下文、显示中文错误并保留表单输入。
- 每张表单使用固定交易 UUID、同步保存状态及成功状态保护，防止连续点击重复插入。完整原始表单以 JSON 保留在 `originalInput`，包含未裁剪的金额、描述及可选文本；持久字段中的空可选文本保存为 `nil`。
- 来源与目标账户均保持未指定；未创建虚拟账户，也未新增账户余额计算。原模型中非本人付款、内部转账和余额调整等类型继续保留，但本阶段表单不提供这些类型。
- “已保存记录”仅展示最近保存的 10 笔交易，供确认本地保存，包含描述、类型、两位小数金额、日期及分类；不提供完整账本、详情、编辑、删除、筛选或统计。
- 当时未实现旧计划 Stage 06–20 功能（历史状态，Stage 06–07 后续已完成）。首页自然语言输入仍是内存草稿，“记一笔”不会解释或保存交易。

### 变更文件

- `SimpleLedger/Transactions/SGDAmount.swift`：整数分金额解析、范围校验与两位小数格式化。
- `SimpleLedger/Transactions/ManualTransactionSaver.swift`：手动表单数据、验证、原始输入快照、独立保存上下文和重复提交保护。
- `SimpleLedger/Features/Transactions/ManualTransactionView.swift`：原生手动记账表单与中文反馈。
- `SimpleLedger/Features/Transactions/SavedTransactionsView.swift`：最近 10 笔已保存交易的只读查看页。
- `SimpleLedger/Features/Home/HomeView.swift`：两个入口、保存成功提示及自然语言功能说明。
- `SimpleLedger/ContentView.swift`：预览补充内存模型容器。
- `SimpleLedgerTests/ManualTransactionTests.swift`：8 项金额、校验、保存、失败重试、防重复及磁盘重开测试。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：保留原 2 项回归，新增手动支出／收入、连续点击、终止重启及输入校验的 2 项 UI 测试。
- `PROGRESS.md`：本阶段记录、验证、验收方法及授权状态。

### 本次验证

- Xcode 27.2，`SimpleLedger` scheme，Debug，iPhone 18 Pro 模拟器，iOS 27.2。
- 本次应用构建为 `BUILD SUCCEEDED`，不是沿用 Stage 04 历史结果。首次访问模拟器受环境权限限制，获准后正常完成构建。
- 首次测试构建因新增测试中 `#require` 的可抛出表达式缺少内部 `try` 而失败，已修正；该次没有运行测试，不计为测试通过。
- 完整测试运行中，13 项单元／持久化测试（原 5 项＋新 8 项）及 3 项 UI 测试通过；另 1 项 UI 测试因模拟器文本光标位置导致测试替换金额时遗留一个字符而失败。已改用新表单独立验证空描述，单独重跑该项为 `TEST SUCCEEDED`，0 失败。最终 13 项单元／持久化与全部 4 项 UI 均有通过记录；不将前次整体 `TEST FAILED` 误记为全套一次通过。
- 已确认新增 UI 测试 `testManualExpenseIncomeAndRepeatedTapSurviveRelaunch` 通过（43.946 秒）：支出／收入、快速双击保存及应用终止重启后的记录检查均通过；其余测试的最终通过记录见上一条。
- 已验证：`5.8` 精确保存为 580 分、收入保存、空可选字段、无账户默认状态、原始输入保留、新加坡日期、非法金额与溢出不入库、同一表单连续保存只生成一条、模拟保存失败回滚并成功重试、磁盘存储重开、应用终止重启后记录保留、原首页与导航回归。
- `git diff --check` 通过。保留原 Xcode 项目配置；构建工具自动移除的简体中文支持声明已恢复，无项目配置最终差异。
- 本阶段本地提交说明为 `Add Stage 05 manual transaction entry and local persistence`，不自动推送。
- 保存失败通过注入写入错误验证；不将此等同于真实磁盘空间耗尽或真机异常验证。本阶段未做真机验收或全面回归。UI 测试会在模拟器保留带唯一后缀的 Expense／Income 测试记录，不清除已有数据。
- 临时日志与结果：`/tmp/SimpleLedger-Stage05-build.log`、`/tmp/SimpleLedger-Stage05-tests.log`、`/tmp/SimpleLedger-Stage05-tests.xcresult`、`/tmp/SimpleLedger-Stage05-tests-retry.log`、`/tmp/SimpleLedger-Stage05-tests-retry.xcresult`、`/tmp/SimpleLedger-Stage05-validation.log`、`/tmp/SimpleLedger-Stage05-validation.xcresult`。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO test
```

### 手动验收 Stage 05

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 首页进入“手动记账”，确认日期为新加坡今天。选择“个人支出”，输入金额 `5.8`、描述“午餐”，选择“正餐”，商户或地点和备注留空，点击“保存”。确认表单关闭，首页显示“已保存到本机。”。
3. 打开“已保存记录”，确认存在该支出且显示 `SGD 5.80`。在 Xcode 测试导航器运行 `expenseSavesExactCentsAndBlankOptionalFields`，核对实际存储值为 580 整数分且可选账户、商户和备注为空。
4. 再次手动记账，切换“个人收入”，确认分类变成家庭转账、兼职收入、奖学金/补助、其他收入；保存 `12.50` 的收入后确认查看页显示正确类型、分类和金额。
5. 在模拟器结束应用进程，再从应用图标重新打开；进入“已保存记录”，确认刚才两笔仍存在。不要卸载应用或清除模拟器数据。
6. 分别尝试金额 `0`、`-5`、`5.801`、非数字、超范围金额，以及空描述；确认提示错误、表单内容保留且没有新增记录。可通过粘贴输入键盘未直接提供的字符。
7. 用新的描述保存一笔有效交易，快速连续点击“保存”；确认查看页只新增一条。运行 `repeatedSaveForOneFormCreatesOnlyOneRecord` 和新增 UI 测试进一步核对。
8. 返回首页输入中文句子并点击“记一笔”，确认仍明确说明本次输入尚未保存；检查账本、账户、设置可往返，首页文字仍保留。
9. 下一阶段为 **Stage 06（编辑和删除交易）**；必须等待用户明确批准后才开始。

## Stage 04：交易数据模型

- 日期：2026-11-01（Asia/Singapore）；授权范围仅本阶段。
- 新增 SwiftData `LedgerTransaction`，包含唯一 UUID、交易日期、类型、分类、描述、可选商户或地点、`Int64` SGD 分、可选来源/目标账户 UUID、备注、完整原始输入、AI 处理状态、复核状态、可选结算状态、创建/修改时间戳。
- 五种类型分别表示个人支出、个人收入、非本人付款、内部转账和余额调整；分类覆盖规定的 10 个支出分类和 4 个收入分类，转账/调整可以没有分类。
- 日期写入时统一到 `Asia/Singapore` 公历当天零点；内部时间戳保留完整时间。未来显示和筛选必须使用相同日历。
- 金额字段只使用 `Int64`，本阶段不做金额解析、转换或算术。个人收支、代付、转账约定使用正数金额；余额调整使用有符号差额。后续保存流程须校验金额、类型/分类及账户组合，并检查算术溢出。
- 账户引用可空；无账户个人支出的默认复核状态仍为 `notRequired`。类型和状态使用稳定的 Codable 枚举值，未来计算须排除待复核或已拒绝交易；本阶段没有计算逻辑。
- 原 SwiftData 容器增加交易模型，保留模板 `Item` 和已有本地存储配置，明确关闭 CloudKit。没有新增手工迁移代码或清空现有数据库，没有新增示例交易。
- 创建时间、ID、原始输入限制外部修改；未来编辑流程须同步维护修改时间。UUID 唯一约束仅提供模型基础，不代表离线队列或重试幂等流程已完成。
- 首页、导航和提交说明未变；未新增创建/编辑界面、账户管理、余额计算、AI、报表或导出。

### 变更文件

- `SimpleLedger/Models/LedgerTransaction.swift`：交易持久化模型和新加坡交易日期语义。
- `SimpleLedger/Models/TransactionTypes.swift`：交易类型、固定分类及 AI/复核/结算状态。
- `SimpleLedger/SimpleLedgerApp.swift`：在原容器中注册模型并明确仅本地存储。
- `SimpleLedgerTests/SimpleLedgerTests.swift`：替换模板测试，新增 5 项模型与持久化测试。
- `PROGRESS.md`：本阶段记录、验证、验收方法及授权状态。

### 本次验证

- Xcode 27.2，`SimpleLedger` scheme，Debug，iPhone 18 Pro 模拟器，iOS 27.2。
- 改动前基线及改动后构建均为 `BUILD SUCCEEDED`。首次受沙箱限制无法访问 CoreSimulator，获准使用模拟器服务后完成构建；不是项目编译错误。
- 本次 `TEST SUCCEEDED`，5 项模型/持久化测试及 2 项现有 UI 测试全部通过，0 失败。
  - 无账户个人支出、空可选字段、默认状态、原始输入及新加坡日期跨日边界保存正确。
  - 唯一 UUID 约束生效；同一 ID 保存后只有一条记录。
  - 关闭并重开临时磁盘存储后，全部字段和 `9_007_199_254_740_993` 分精确保留。
  - 五种类型、全部分类和状态、负数余额调整、双账户转账的字段持久化通过；未测试或实现余额计算。
  - 既有提交提示、输入保留及三个目的地往返 UI 测试通过。
- `git diff --check` 通过。首页和导航源文件、Xcode 项目配置没有最终差异。
- 生成的 `Info.plist` 确认为 iPhone（`UIDeviceFamily = [1]`）、简体中文（`zh-Hans`）及显示名称“简记”。
- 临时日志：`/tmp/SimpleLedger-Stage04-baseline-authorized-build.log`、`/tmp/SimpleLedger-Stage04-build.log`、`/tmp/SimpleLedger-Stage04-tests.log`、`/tmp/SimpleLedger-Stage04-tests.xcresult`。

复现命令（在项目根目录运行）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO test
```

### 手动验收 Stage 04

1. 打开现有 Xcode 项目，在 iPhone 模拟器运行；按下文步骤确认首页、尚未保存提示及三个导航入口仍正常。
2. 在 Xcode 测试导航器运行 `SimpleLedgerTests` 和 `SimpleLedgerUITests`，或使用上述命令。
3. 模型测试应验证无账户支出、日期跨日边界、唯一 ID、磁盘重新打开后字段完整及整数金额精度、全部类型/分类/状态的持久化。
4. 本阶段没有可见的交易创建入口；不通过首页验证保存，首页仍明确提示输入尚未保存。

## 历史应用验证：Stage 01–03

- 日期：2026-11-01（Asia/Singapore）。
- 工具与目标：Xcode 27.2，`SimpleLedger` scheme，Debug，iPhone 18 Pro 模拟器，iOS 27.2。
- 构建：`BUILD SUCCEEDED`。
- UI 测试：`TEST SUCCEEDED`，共 2 项，0 失败。
  - `testSubmissionShowsNoticeAndKeepsInput`：确认指定占位文字，输入后提交显示“记账功能尚未开放”和“本次输入尚未保存”，关闭提示后保留输入。
  - `testPlaceholderNavigationKeepsInput`：账本、账户、设置均可打开并返回，返回后保留输入。
- 配置核对：生成的 `Info.plist` 中 `UIDeviceFamily = [1]`，`CFBundleDevelopmentRegion = zh-Hans`，`CFBundleDisplayName = 简记`；项目禁用 Mac Catalyst 和 Mac 兼容支持。
- 差异检查：`git diff --check` 通过。
- 此次只运行了 UI 测试目标；模板单元测试不作为财务正确性证据。
- 原始日志位于本机临时目录，可能被系统清理：`/tmp/SimpleLedger-Stage1-build.log`、`/tmp/SimpleLedger-Stage1-tests.log`、`/tmp/SimpleLedger-Stage1-tests.xcresult`。

复现命令（在项目根目录运行；若本机设备不同，替换模拟器名称）：

```sh
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -parallel-testing-enabled NO -only-testing:SimpleLedgerUITests test
```

## Stage 01–03 已变更文件

- `SimpleLedger.xcodeproj/project.xcproj`：iPhone 目标、简体中文、应用显示名称及支持平台配置。
- `SimpleLedger/ContentView.swift`：替换模板列表及示例数据操作，提供导航容器。
- `SimpleLedger/Features/Home/HomeView.swift`：中文输入区、提交说明、键盘收起。
- `SimpleLedger/Navigation/AppDestination.swift`：三个导航目的地定义。
- `SimpleLedger/Navigation/DestinationPlaceholderView.swift`：共用占位页面。
- `SimpleLedgerUITests/SimpleLedgerUITests.swift`：两项界面行为测试。
- Stage 01–03 保留原有 `SimpleLedgerApp.swift` 中的 SwiftData 容器及 `Item.swift`；Stage 04 在容器中新增交易模型。

## 已知问题与验证范围

- 已执行的构建和 UI 测试没有发现阻塞性缺陷；不代表已完成全面回归或真机验收。
- **UI-01（待排查）**：两项 UI 测试在聚焦输入区后均记录 `Invalid frame dimension (negative or non-finite).` 运行时布局警告，见历史测试日志第 508、605 行。测试最终通过，但警告根因和实际视觉影响尚未确认。本次仅记录；需要在后续明确获批的修复工作中排查，不能据此自动修改应用。
- Stage 04 回归再次出现 UI-01，见 `/tmp/SimpleLedger-Stage04-tests.log` 第 510、607 行，两项 UI 测试均通过；本阶段未修改布局，也未宣称修复该历史警告。
- Stage 05 UI 测试再次出现 UI-01，见 `/tmp/SimpleLedger-Stage05-tests-retry.log` 第 354、521、622、720 行；相关 UI 行为最终通过，未宣称修复历史警告。
- Stage 06 UI 测试再次出现 UI-01，见 `/tmp/SimpleLedger-Stage06-tests.log` 第 406、682、849、964、1060 行；最终编辑／删除重跑仍有相同警告，测试通过，未扩大范围修复历史布局问题。
- Stage 07 的既有录入／编辑／导航测试仍记录 UI-01，见 `/tmp/SimpleLedger-Stage07-tests.log` 第 476、782、948、1063、1159 行；本次所有测试通过，未宣称修复历史警告。
- 账本暂不显示账户名称：Stage 13 已有 SGDAccount 模型，旧交易账户 UUID 保留且不自动匹配；账户管理／选择界面属于未获批 Stage 14，不伪造账户信息。
- 构建产生 App Intents 元数据提取跳过警告，原因是项目未依赖 `AppIntents.framework`；本应用当前没有相关功能，构建成功。
- 当前最低 iOS 版本仍为项目原有的 27.2；部署兼容性与真机说明留待 Version 4.0 的 Stage 29 获批后检查（旧计划为 Stage 28）。
- 当前 `Item` 仍作为模板模型保留；Stage 04 的正式交易模型用于手动保存／编辑／删除，Stage 08–09 的 RawEntry 用于首页原文保存。只有成功点击“保存记录”的原文才持久化，未提交草稿仍仅在内存。Stage 10 历史、Stage 11 原文多选删除、Stage 12 关联维护及 Stage 13 账户模型已完成；Stage 14 未获批。
- 手动收支保存、Stage 06 编辑／删除、Stage 07 分组账本以及 Stage 08–11 RawEntry 已完成相应历史验证。API、Keychain、新账户计算、三分区/候选持久化/全量批准、汇总/昨日统计、CSV、正式账本批量管理及每日通知均未实现/未验证；XLSX 要求已废止，不是待开发功能。
- Stage 08 的两项首页／导航 UI 回归再次出现 UI-01，见 `/tmp/SimpleLedger-Stage08-tests.log` 第 291、387 行；测试通过，未修改或宣称修复历史布局问题。Stage 08 当时未提供 RawEntry UI，Stage 09 加入首页保存；Stage 10 已完成历史查看，Stage 12 已补关联维护；仍无实际 AI 转录/候选批准流程。
- Stage 09 的 UI 测试仍出现 UI-01，全部通过；实际断网、真机、真实磁盘故障及账户余额验证的限制见 Stage 09 记录。
- Stage 10 所选 15 项单元／持久化及 4 项 UI 最终通过；中断后的补跑及仍保留的 UI-01、长文本视觉／大字体／真机未测范围见本阶段完成记录。

## 手动验收现有界面

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 确认首页为“简记”，输入区显示“例如：今天中午吃蛋包饭花了5块8”。
3. 输入一句话，点击“完成”收起键盘，再点击“保存记录”；确认原文已保存但尚未入账，输入清空。空白输入不能保存。
4. 进入“历史记录”查看原文与新加坡创建时间，默认未转录，切换两类后重开应用确认保留；“账本”仍是正式分组交易，账户、设置仍为占位页面。四个入口往返均保留未提交草稿。
5. 可在 Xcode 测试导航器运行 `SimpleLedgerUITests`；历史保存/切换/重启和隔离空态、原空白拒绝/导航/手动记账/编辑删除及 Stage 11 原文批量删除测试均保留。各阶段实际运行范围见对应记录，Stage 12 运行了两项原文删除 UI 回归；Stage 13 无界面改动，本次未运行 UI。

## 文档维护记录

- 2026-11-01：创建根目录 `AGENTS.md` 与本文件，记录永久约束及 20 阶段状态；仅文档改动，未新增应用功能。核对现有实现和历史构建/测试日志，补记此前未报告的布局警告 UI-01，并检查文档差异；本次不重复运行应用构建或测试。
- 2026-11-01：按用户仅 Stage 04 授权完成交易模型、模拟器构建、5 项模型/持久化测试和 2 项 UI 回归；记录保留的 UI-01，更新下一未完成阶段为 Stage 05，下一已批准阶段为“无”。
- 2026-11-02：按用户仅 Stage 05 授权实现手动创建、精确整数分金额、本地保存与只读验证；应用构建通过，测试编译及界面测试输入方式已修正，13 项单元／持久化与 4 项 UI 测试最终均通过。下一未完成阶段为 Stage 06，下一已批准阶段为“无”；Stage 06 未开始。
- 2026-11-02：按用户仅 Stage 06 授权实现共用编辑表单、按原 ID 更新和确认删除；应用构建通过，20 项单元／持久化及 5 项 UI 测试最终均通过；新增 UI 测试已适配系统确认弹出框后单独重跑。补充 Stage 05 本地提交并修正遗留的测试等待表述。下一未完成阶段为 Stage 07，下一已批准阶段为“无”；Stage 07 未开始。
- 2026-11-02：按用户仅 Stage 07 授权实现按日期分组账本、类型金额显示及复用编辑入口；本次构建及 26 项单元／持久化、6 项 UI 测试全部通过，0 失败。当时下一未完成阶段为旧 Stage 08（账户管理），下一已批准阶段为“无”；旧 Stage 08 未开始。
- 2026-11-02：按本次纯文档授权切换到用户 `PROJECT_PLAN.txt` Version 2.0 的 28 阶段计划，只更新 `AGENTS.md` 和本文件；保留 Stage 01–07 实现、失败／重跑与验证历史，补齐已完成阶段提交引用，明确新版 Stage 08 RawEntry 未开始、下一已批准阶段为“无”。本次只检查文档、差异及受保护文件不变，未重跑应用构建／测试；详见上方文档切换记录。
- 2026-11-02：按用户仅 Stage 08 授权新增独立 RawEntry 模型并注册原容器；本次构建成功，31 项单元／持久化与 2 项首页／导航 UI 回归全部通过，含旧 schema 扩展和磁盘重开。保留历史及 UI-01，补齐文档切换提交 `ec2590e`；下一未完成阶段为 Stage 09，下一已批准阶段为“无”，未开始 Stage 09。
- 2026-11-02：按用户仅 Stage 09 授权实现首页只保存 RawEntry，成功清空、失败保留与防连点；本次构建及 36 项单元／持久化、4 项 UI 均通过，真实重启后两条原文与旧账本数据只读核查通过。补齐 Stage 08 提交 `02e1472`，保留历史和 UI-01，明确实际断网／真机未测。下一未完成阶段 Stage 10，下一已批准阶段“无”。
- 2026-11-02：按用户纯文档授权同步 Version 3.0，仅更新 `AGENTS.md` 和本文件；记录 actual 与 0～2 条账户变动、支付方式、迁移及 Stage 13–28 影响，保留 Stage 01–09 历史并补齐 Stage 09 提交 `33469bb`。只检查文档／差异和文件摘要，未重跑应用构建／测试、未操作数据库，主计划保持原内容和未跟踪状态。下一未完成 Stage 10，下一已批准“无”，完成后停止；提交说明 `Align documentation with Version 3.0 financial model`。
- 每次完成一个获批阶段后，必须更新阶段表、完成日期、实际实现、变更文件、构建／测试证据、已知问题、手动验收步骤和 Git 提交引用（新提交先记录准确说明，最终报告给出哈希，后续补齐）。阶段完成后将“下一已批准开发阶段”设为“无”，一个阶段的授权不延续到下一阶段；仅当用户另行明确批准具体下一阶段时记录该授权。保留历史，不依赖旧聊天交接。
- 2026-11-03：仅恢复 Stage 10 中断现场并更新本文件。核实历史入口、只读列表、4 项单元测试及 UI 测试改动已落盘；中断前应用构建成功，但无可核实 Stage 10 测试结果。保留全部源码／配置差异和未跟踪文件，未恢复开发、未运行新构建／测试、未操作数据库、未提交。Stage 10 仍中断且未确认完成，下一已批准阶段“无”；等待用户另行授权恢复，Stage 11 未开始。
- 2026-11-03：用户重新明确授权仅 Stage 10，复核并保留已有代码，补齐模拟器构建、15 项单元／持久化和 4 项 UI 验证；首轮末项 UI 因会话中断无完成结果，随后只补跑该项并通过。恢复有效简体中文配置，同步本文件及 `AGENTS.md`，保留所有中断与 Stage 01–09 历史；Stage 10 完成，下一未完成 Stage 11、下一已批准“无”，不开始后续开发。提交说明 `Add Stage 10 raw entry history screen and verification`。

- 2026-11-03：仅 Stage 11 获批并在用户恢复授权后完成，保留有效改动；新增原文 UUID 多选、危险确认和隔离删除／回滚。模拟器构建成功，48 项单元／持久化和 7 项 UI 最终通过（3 项新 UI 首轮定位失败，修正后单独补跑通过）；真实磁盘原有 8 条原文及 11 笔交易全字段摘要不变。补齐 Stage 10 提交，保留旧历史及 UI-01，仅同步 AGENTS 两处当前状态。下一未完成 Stage 12、下一已批准“无”，不实施后续阶段；提交说明 `Add Stage 11 raw entry selection and safe batch deletion`。
- 2026-11-03：按综合主计划更新的纯文档授权，将三份文件统一到 Version 4.0/29 阶段；保留并核实 Stage 01–11，补齐 Stage 11 提交 `44182f2`。新增语义长文、全部候选持久化及明确批准、昨日统计/本地通知规则，Stage 28 为通知、29 为最终交付。仅文档与历史证据检查，未重跑应用构建/测试、未操作数据库；源码/测试/构建配置摘要不变，外部 Xcode 界面状态变化见上方例外。主计划本次纳入本地 Git 文档提交，提交说明 `Update master plan to Version 4.0 with approval workflow and daily notifications`。下一未完成 Stage 12、下一已批准“无”，完成后停止。

- 2026-11-03：仅 Stage 12 获批并完成：增加可空交易来源快照、已有交易一对多关联、缺失/冲突处理及删除前安全保留，保留原文历史 ID 和旧处理状态。构建成功；首轮新增测试编译失败修正后，58 项单元/持久化及 2 项 UI 全部通过；真实 9 条原文/11 笔交易的既有字段摘要不变。补齐 Version 4.0 文档提交 `89349c1`，同步 AGENTS 当前状态，保留历史并停止；下一未完成 Stage 13，下一已批准无。提交说明 `Add Stage 12 safe raw entry relationships and compatibility tests`。

- 2026-11-03：仅 Stage 13 账户模型范围获批并完成：新增 SGDAccount 和四种真实 SGD 类型、稳定 ID／名称／别名／Int64 初始余额，原容器增量注册；旧财务字段不改，两层交易结构仅记录设计。构建及 63 项单元／持久化通过，修正新测试隔离警告后受影响 1 项补跑通过；真实 9 条原文／11 笔交易摘要不变。补齐 Stage 12 提交 `0ec07cb`，保留历史并停止；下一未完成 Stage 14，下一已批准无。提交说明 `Add Stage 13 SGD account model and compatibility tests`。
