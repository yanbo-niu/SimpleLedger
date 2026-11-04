# SimpleLedger（简记）开发进度

最后更新：2026-11-04（Asia/Singapore）

## 当前授权与状态

- 当前请求：用户明确授权 **仅 Stage 24（重试、恢复与幂等批准防重）**，并同意“链路审查与恢复规则、实现及故障测试、模拟器验证与文档提交”三个内部批次连续完成，允许超过 10 分钟。三份根文档已完整阅读；核实 Stage 23 提交 `e0de43d`、现有原文→候选→批准→正式账本／核算链路及历史证据，初始工作区干净。
- 权威规范：`PROJECT_PLAN.txt` Version 4.0／29 阶段。主计划中的进度是修订时历史快照，实际状态以本文件及源码为准；本次未修改主计划。
- **Stage 24 已完成并停止。下一未完成阶段：Stage 25；下一已批准阶段：无。Stage 25–29 未获授权。**
- 本次完成按原文独立的本地恢复、保存成功但返回错误时的持久结果核对、孤立候选／历史来源防重保护、明确失败项重试及按日期未完成查询。候选继续独立于正式账本，批准仍为单次原子保存，余额仍从现存有效正式交易重算；未改持久 schema 或原存储位置。
- 最终应用／测试构建、**336 项单元／持久化（35 组，新增 45 项）及 5 项不同的相关 UI 全部取得通过结果**。保留独立构建导致一轮单元目标未执行、重新构建后完整补跑的记录。原有 9 条原文、11 笔交易及空账户／Item 表逐行摘要不变。真实 API／真机、真实磁盘耗尽／断电未测；未知或损坏的来源／候选仅保留并保护，没有自动猜测修复入口。CSV 与通知未实施。

## 新会话交接：现状与新版要求

- 现有项目：`SimpleLedger.xcodeproj`；应用在 `SimpleLedger/`，包括 `Models/`、`Transactions/`、`Features/Home/`、`Features/Transactions/`、`Features/Ledger/` 和 `Navigation/`。单元／持久化测试在 `SimpleLedgerTests/`，UI 测试在 `SimpleLedgerUITests/`。继续使用现有项目、配置和本地 SwiftData 容器。
- Stage 01–14 已验证手动正式交易、分组账本、原文保存／历史／多选删除、来源安全和 SGD 账户管理；Stage 15–17 已完成两层财务核算、迁移及专项验证；18–19 为日期／分类汇总；20 为安全 OpenAI 设置；21 为独立语义解析；22 已接入主动转录、独立候选存储及三分区，23 已完成候选编辑与一致批准，24 已完成确定性恢复、防重及按日期未完成查询。原四实体保留，新增两个候选实体；继续使用原 SwiftData 容器与存储位置。
- 财务存储保留旧 `amountCents/type/sourceAccountID/destinationAccountID`，新增可空有符号 `actualAmountCents`、最多两组账户 UUID／有符号分、可选支付方式、财务版本／有效状态／复核原因。`nil actual` 表示尚未确定，不等于 0。`FinancialEngine` 独立计算余额及个人总收入／支出／净额；`FinancialLedgerReader` 只读已持久化正式账目，排除未确认／待复核数据，不改初始余额，不以旧类型或变动合计代替 actual。Stage 18 已实现日／月／前一自然日计算和一级分类界面，Stage 19 已完成整年／含首尾自定义范围及统一半开日期判断；Stage 24 已接入按日期综合原文／候选未完成状态查询，Stage 28 可复用；Stage 23 的可靠批准／无需入账凭据继续保留。
- 普通手动收支保存时写入两层值，明确选择账户默认同额，未指定／人民币消费没有 SGD 账户变动；保存是手动确认。Stage 16 在共用表单加入“资金往来”及可展开编辑的账户变化，支持非个人 SGD 收付、守恒双账户转账、余额调整和部分承担；账户行左滑可记录调整。账本显示 actual、各独立账户变化及复核提示，余额从现存有效记录重新计算。未增加生活场景子类型、RMB 账户或换汇。
- 旧明确普通手动交易一次迁移为有效两层记录；旧未知／双向／异常方向账户、无效金额／分类、特殊类型及无法证明确认的 AI 状态保留原字段并标待复核。重复启动不重新推断或追加影响。旧复杂引用在普通编辑时默认保留，用户明确选择才能替换；已有有效独立金额记录现在可分别编辑实际个人金额与账户变化，默认保留独立值，不强制改为同额。旧特殊记录财务含义未定时仍不自动解释或批准；未解决记录在账户页明确提示未计入。
- 首页已改为“保存记录”，保存非空白完整原文及真实当前时间，成功才清空，失败保留并提示中文错误；未点击保存的文字仍为内存草稿。“已保存记录”原入口仍指正式账本交易，不是原文历史。已有 `originalInput` 是手动表单快照，不能当作 RawEntry 来源关联。
- 保存原文只调用本地 SwiftData，不发 AI 请求、不入账、不依赖网络。历史默认“未转录”，用户点击单条或多选后的“AI 转录”才发送所选原文、原创建时间和必要真实账户信息；失败原文和错误保留，可主动重试。待确认候选可逐笔编辑／增删并明确批准，待确认原文不可删除；合法完成组可独立删除原文，批准凭据和正式账本保留。
- 历史已提供“未转录／待确认／已入账”三分区。候选组／候选分别使用稳定 UUID，组保存原文与创建时间快照，每笔保留组与来源 ID。旧 succeeded、needsReview 或历史／反向来源关联在待确认中标“待核对”，不视作批准且不允许重转录。Stage 23 完整批准凭据驱动已入账分区，空组明确完成显示“已处理，无需入账”；旧来源仍不自动视为批准。既有手动正式交易保留，Stage 24 已补本地状态恢复；未知／损坏证据保守保留并阻止危险重试。
- 新版 AI 按完整含义和上下文处理长段落，不用固定关键词表判定；候选分别表达 actual、0～2 条 SGD 账户变动、支付方式、分类/用途及歧义。本地严格校验；提供真实账户稳定引用/名称/类型，唯一银行账户且明确卡付时匹配，未说明来源则留空，重要歧义待复核，不编造账户或模糊数字交易。仅 RMB 数值缺 SGD 等值不能换算；仅“微信”不能认定人民币支付，可选账户缺失本身不构成歧义。
- 待确认候选不影响余额、财务汇总或昨日完成支出，已通过真实候选持久化隔离测试；未来 CSV 也必须排除候选。处理占用先保存，候选与原文待确认状态一次提交，失败回滚；旧来源／成功组锁定、取消及晚到响应保护已实现。历史重开按持久凭据恢复本地状态，不调用 AI。Stage 23 已实现单次保存的整组批准、持久凭据及重放防重，删除正式交易后也不重建；Stage 24 已完成正常中断恢复及异常防重覆盖，未提供任意损坏数据的自动修复。
- CSV 取代 XLSX，按所选含端点日期范围导出正式交易。Stage 26 可选删除默认保留，先由用户确认文件已保存，再二次危险操作确认并显示笔数；仅删除本次导出交易 ID 快照，不重新按日期查询、不删除原文，取消不删，余额须重算。独立账本批量删除属于 Stage 27。
- Version 4.0 CSV 每行一笔已批准有效正式交易，排除未转录/待确认；保留 actual、支付方式、两个账户各自名称/有符号变化，以及日期、内容、类型/用途、类别、商家、备注、适用复核/结清信息，可加稳定交易 ID。不可只导出账户变化总和，也不可把双账户转账拆成两笔消费；人民币与未指定可辨，金额为数值且不嵌入 `S$`。
- Stage 28 新增可选每日本地通知，默认启用时间为新加坡 08:00，可改时/关闭，每自然日最多一次且不提前。昨日按新加坡前一自然日；相关未转录/待确认优先提醒，否则报告已批准个人支出笔数/总额，包含人民币消费、排除非个人及转账。iOS 无法保证定点后台重算，无法保证新鲜时用通用提醒，打开 App 实时计算；通知、设置/权限/排程均尚未实现。最终回归/迁移与 iPhone 交付移至 Stage 29。
- 原文与正式交易分别管理；删除任一侧不自动删除另一侧，关联必须安全。只保留 iPhone 本地数据，不添加云同步；CSV 不代表已具备完整恢复能力。
- Stage 01–14 的实际验证和手动验收说明保留在下方。历史段落里的“本次”指当时开发阶段；旧首页行为、两类历史、金额约定、未跟踪主计划及当时的下一阶段均是历史事实，当前范围和授权以本页顶部及 Version 4.0 阶段表为准。

## Version 4.0 财务规则、确认流程与待实施影响

以下为 Version 4.0 的完整目标。SGDAccount 基础模型／管理在 Stage 13–14 完成；**Stage 15 的两层交易、保守迁移、普通收支及通用核算，以及 Stage 16 特殊业务录入与独立金额编辑均已完成并通过本次验证**。Stage 17 全面财务专项已完成（该阶段 151 项单元／持久化及 5 项不同的财务 UI 最终通过，具体轮次见阶段记录）；Stage 18 日／月／昨日已批准数值及分类汇总、Stage 19 年度／自定义范围和个人笔数已完成；Stage 22 候选持久化与主动转录及 Stage 23 编辑／最终批准已完成；Stage 24 按日期综合未完成判断和中断恢复已完成；导出和通知仍待各自阶段获批；现有财务字段或测试不代表这些工作流已完成。不撤销历史成果，也不授权后续阶段。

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
| Stage 13 | `b8a67ee` | `Add Stage 13 SGD account model and compatibility tests` |
| Stage 14 | `4136311` | `Add Stage 14 native SGD account management and account selection` |
| Stage 15 | `17d3bc5` | `Add Stage 15 core financial accounting and safe legacy migration` |
| Stage 16 | `d0f4178` | `Add Stage 16 special financial entries and independent account movements` |
| Stage 17 | `3cba29e` | `Verify Stage 17 financial integrity and protect uncertain stored values` |
| Stage 18 | `a96e3f3` | `Add Stage 18 deterministic daily and monthly financial summaries` |
| Stage 19 | `61c66f9` | `Add Stage 19 yearly and inclusive custom-date summaries` |
| Stage 20 | `e74829e` | `Add Stage 20 secure OpenAI settings and connection testing` |
| Stage 21 | `4a2e087` | `Add Stage 21 semantic transaction parsing and strict candidate validation` |
| Stage 22 | `f474079` | `Add Stage 22 user-initiated transcription and persistent pending candidates` |
| Stage 23 | `e0de43d` | `Add Stage 23 candidate review editing and atomic group approval` |
| Stage 24 | 本次提交，哈希见完成报告 | `Add Stage 24 deterministic recovery and persistent idempotency safeguards` |

## Version 4.0 的 29 个阶段（对应 PROJECT_PLAN.txt 第十三节）

状态“已完成”表示已有实现及相应历史验证，不代表后续阶段已获批准。Stage 01–12、Stage 13 账户模型范围、Stage 14 账户界面范围及 Stage 15–24 已完成；Stage 25–29 仍未获授权。详细要求以 `PROJECT_PLAN.txt` 为准；本次内部三个批次均属 Stage 24，不扩展为后续阶段授权。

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
| 14 | 本次授权：SGD 账户添加／改名／类型／别名／初始余额设置更正；复用收支表单选已有账户或未指定。主计划的人民币支付／两层变动编辑随相应字段后续落地 | 本次账户界面范围完成（2026-11-04） | 构建成功；76 项单元／持久化及 7 项 UI 最终通过，保留两次新增 UI 定位失败与补跑记录；真实旧数据摘要不变 |
| 15 | 普通个人收支与账户变化独立核算；已选 SGD 账户默认同额，未指定／人民币消费无账户扣款但计 actual；编辑、删除、切换方式后余额／个人统计正确 | 已完成（2026-11-04） | 最终 iPhone 构建成功；106 项单元／持久化与 17 项 UI 全通过；补强启动隔离后 14 项集成补跑通过；冻结旧 schema 迁移及真实数据不变核对通过 |
| 16 | actual=0 的非个人 SGD 流入／流出、双账户转账、明确余额调整；允许部分承担 actual≠账户变化；守恒且不虚增收支 | 已完成（2026-11-04） | 应用及测试构建成功；累计 126 项单元／持久化、8 项相关 UI 最终通过；保留失败／补跑记录，真实数据逐行摘要不变 |
| 17 | 财务专项测试：普通收支/未指定/人民币/非个人/转账/部分承担、编辑删除、改名重分配/方式切换、溢出/重复余额防护、旧 schema 升级；核算仅接收有效正式交易，候选实际隔离测试留待 22–24/29 | 已完成（2026-11-04） | 最终模拟器构建／测试构建成功；151 项单元／持久化通过，5 项不同的财务 UI 最终通过；两处异常数据边界先失败后修复，保留 UI 输入失败／补跑记录；原数据摘要不变 |
| 18 | 新加坡自然日/月汇总、昨日已批准个人支出笔数与总额；人民币/未指定计入，actual=0 和未批准排除，零笔/历史增改删刷新；不排通知 | 已完成（2026-11-04） | 最终应用及测试构建成功；167 项单元／持久化及 2 项汇总 UI 全通过，新增 16 项测试；独立差异／截图审查通过，原数据摘要不变 |
| 19 | 年汇总、含端点日期筛选、昨日/未来未完成查询共用半开边界；按实际个人金额及分类、支出/收入/个人总笔数汇总；候选状态由 22–24 接入，无图表/通知 | 已完成（2026-11-04） | 应用及测试构建成功；178 项单元／持久化及最终 3 项汇总 UI 通过，新增 11 项测试；截图发现测试定位不足后补强选中断言重跑通过，原数据摘要不变 |
| 20 | OpenAI 设置、Keychain、可配置模型 ID、连接测试；Key 不硬编码或记录日志，失败提示明确 | 已完成（2026-11-04） | 模拟器应用／测试构建成功；207 项单元／持久化及 4 项相关 UI 最终通过，新增 29 项安全测试；源码／应用日志检查和原库摘要核对通过，真实 API／真机未测 |
| 21 | 完整语义/长文多笔候选解析，按原文创建时间解释日期；提供真实账户 ID/名称/类型，唯一银行且明确卡付可匹配，未说明留空、模糊数字不编造；不使用固定关键词触发表，不发布交易 | 已完成（2026-11-04） | 应用／测试构建成功；248 项单元／持久化及 1 项原文保存 UI 通过，新增 41 项；严格 schema／财务边界及原库不变核对通过，真实 API 语义准确率未测 |
| 22 | 用户主动单条/批量转录，候选组本地持久化/来源状态/基本防重、三分区与原文删除安全；重启保留，待补充可保存但不入账，不影响余额/汇总，无批准发布入口 | 已完成（2026-11-04） | 应用／测试构建成功；265 项单元／持久化和 7 项相关 UI 最终通过，新增 17 项；真实旧 schema 升级、候选重启、部分失败、中断恢复、取消防重、财务隔离及原库不变核对通过；真实 API／真机未测 |
| 23 | 全部候选逐笔编辑日期/类别/描述/actual/账户变化/支付方式，删除错误项、添加遗漏项；用户明确批准整组才一致发布，取消仍待确认，重要歧义解决、首次发布即幂等且不留半组账目 | 已完成（2026-11-04） | 应用／测试构建通过；291 项单元／持久化及 8 项相关 UI 最终通过，新增 26 项；整组回滚／持久防重／旧候选 schema 升级／原库不变核对通过，保留失败与补跑记录 |
| 24 | 主动重试、批量部分失败和候选保存/批准中断恢复；稳定凭据防重复转录/批准/重启重放，保护已编辑候选和成功组，删除后不重建；不在联网恢复后自动处理 | 已完成（2026-11-04） | 应用／测试构建通过；336 项单元／持久化、5 项不同相关 UI 最终通过，新增 45 项；保存前后故障、部分失败、磁盘重开、历史缺失引用及未完成查询验证；原库摘要不变，保留一次单元目标未执行后的补跑记录 |
| 25 | 含端点 UTF-8 CSV，仅已批准有效正式交易，每笔一行保留 actual/支付方式/两账户各自名称与有符号变动及其他规定字段；排除原文/候选，人民币与未指定可辨、非个人 actual=0；正确转义/数值与原生分享兼容 | 未开始 | 未运行 |
| 26 | 导出后默认保留，确认已保存及二次删除确认，按导出交易 ID 快照删账保留原文；取消不删、新增不误删、余额更新，过大时经批准拆分 | 未开始 | 未运行 |
| 27 | 正式账本多选批量删除及二次确认；只删选中交易，原文不受影响，余额与汇总更新 | 未开始 | 未运行 |
| 28 | 可选每日支出本地通知：默认新加坡 08:00、改时/停用/权限、每日最多一次且不提前；昨日未完成优先提醒，否则已批准支出笔数/金额；不保证定点后台重算，必要时通用提醒与应用内实时摘要 | 未开始 | 未运行 |
| 29 | 原文→三分区→语义长文 AI→候选持久化/编辑增删→明确批准→两层核算→昨日汇总/通知→CSV/安全删除端到端回归；幂等/恢复、Stage 01–11 数据迁移、界面及 iPhone 交付，未实测如实记录 | 未开始 | 未运行 |

## Stage 24：重试、恢复与幂等批准防重（已完成）

- 日期：2026-11-04（Asia/Singapore）。用户仅授权本阶段，并同意三个内部批次连续完成。保留 Stage 01–23 源码、测试、历史记录、原 SwiftData 容器与数据库，不自动进入 Stage 25。

### 实际实现与安全边界

- `WorkflowRecovery` 只依据已提交的本机证据恢复 RawEntry 元数据；每条原文使用独立上下文／单次保存，失败只回滚该原文，报告失败项并继续其他项。重复恢复无变化时不写入；不修改原文／原创建时间、不创建候选／正式交易、不改账户或金额。
- 有效组批准凭据优先：原文恢复为 succeeded，清理过期令牌与错误，合并保留历史交易 ID。正式交易已独立删除仍保留凭据，不重新发布；无需入账的空组保持合法完成。有效待确认组恢复 needsReview，候选 ID、版本及用户编辑全部保留；仅失去活动任务且没有处理证据的占用恢复为可主动重试的 failed。
- 进程内活动令牌在占用保存前登记，其他页面的本地恢复不能夺取正在执行的请求；服务层重新读取来源、持久令牌、候选及正式来源，防重不依赖按钮禁用。取消使旧请求失去写入权，旧响应早于／晚于新尝试完成都不能覆盖新候选或用户修改。网络恢复、页面读取、应用重开均不主动调用解析器；用户再次点击才重试失败项。
- 保存成功但调用方丢失返回结果时：批准服务在独立上下文核对完整凭据并返回原正式交易 ID；候选保存核对原组 ID／来源及完整持久候选；本地恢复核对目标元数据。未能确认时提示重新读取，不误称财务一定未入账；再次操作仍先检查持久结果。
- 只剩候选明细而组引用缺失、来源快照冲突、组不完整、部分批准凭据、历史交易引用缺失等情况保留原数据并阻止不安全的转录／批准／原文删除。旧 succeeded 无可靠批准凭据时不因存在候选而变成可批准状态；不根据同样文字猜测关联。有效批准不会因其他来源失败被回滚。
- 历史“重试读取”执行本地恢复再重新读取。孤立候选来源显示“候选来源不完整，已保留待核对”，没有伪造修复或成功入口。来源缺失的候选组／凭据保留，恢复报告其来源 ID；不重建原文或已删正式交易。
- `UnfinishedWorkReader` 接入此前规划的按日期未完成查询：固定新加坡半开区间，同时检查原文创建日与未批准候选交易日，未知日期使用保留的来源创建时间。引用冲突检查两侧快照，完全缺少可用日期则明确返回未定日期项并保守标未完成；异常日期安全拒绝／归入未定。完整批准／明确无需入账解除相应未完成，旧 succeeded／历史引用本身不算批准。查询只读，不增加通知、界面承诺或财务缓存；Stage 28 可复用。
- 复用 Stage 23 同步主线程、整组校验、单次保存正式交易／来源／凭据；复用现有 Int64 核算和余额重算。没有新增持久字段、类型、迁移、RMB 账户、自动换汇、CSV 或通知。

### 变更文件

- `SimpleLedger/Transcription/WorkflowRecovery.swift`：按原文独立恢复、活动令牌保护、异常证据保留、已提交结果复核。
- `SimpleLedger/Transcription/RawEntryTranscriber.swift`、`CandidateReviewStore.swift`：主动重试预检、孤立候选防重、保存返回丢失恢复及准确错误提示。
- `SimpleLedger/Transcription/UnfinishedWorkReader.swift`：日期范围／前一日未完成状态，只读及保守未知日期处理。
- `SimpleLedger/RawEntries/RawEntryHistory.swift`、`RawEntryBatchDeletion.swift`、`Features/History/RawEntryHistoryView.swift`：异常候选来源显示／删除保护、本地重试读取。
- `SimpleLedgerTests/Stage24TranscriptionRecoveryTests.swift`、`Stage24ApprovalRecoveryTests.swift`、`Stage24WorkflowRecoveryTests.swift`、`UnfinishedWorkTests.swift`：新增故障、持久化、防重、批次及日期边界回归。
- `PROGRESS.md`、`AGENTS.md`：实际结果及授权交接；主计划、模型、财务引擎、项目配置及数据库位置保持原样。

### 本次验证与限制

- 首轮测试构建成功，**331 项单元／持久化（35 组）及 5 项所选 UI 全部通过，TEST EXECUTE SUCCEEDED**。UI 为明确双候选批准／历史／账本／汇总／重启（66.497 秒）、首页保存原文／历史／重启不入账（44.761 秒）、批次部分失败与无自动重试（73.005 秒）、处理中终止／重开／主动重试（44.962 秒）、多笔待确认／财务隔离／重启（79.503 秒）。
- 独立审查补强旧 succeeded 缺凭据不可重新批准、冲突来源快照日期保守判定、异常日期边界；另补批次保存失败／中途取消两项测试。最终应用 **BUILD SUCCEEDED**、测试 **TEST BUILD SUCCEEDED**。最终两项受影响 UI（明确批准／重启 64.350 秒、中断／重开／主动重试 44.350 秒）再次通过；该轮命令虽报告成功，但独立应用构建已移除单元宿主的测试包，日志明确单元目标缺失，因此不计作单元通过。随后重新 `build-for-testing` 并确认测试包存在，仅补跑全部单元／持久化：**336 项、35 组、0 失败，16.592 秒，TEST EXECUTE SUCCEEDED**。没有源码编译或测试断言失败；未重复累计测试数。
- 新增 **45 项**：转录恢复 9 项（其中晚到响应参数覆盖前／后两种顺序）、批准恢复 9 项、本地状态恢复 15 项、未完成查询 12 项。新测试模拟占用保存前失败、占用已保存但返回错误、候选保存前失败／保存后返回错误、失败状态保存失败、批准保存前中断／保存后返回错误、恢复保存失败及取消后晚到响应。磁盘库关闭／重开检查完整原文／创建时间、稳定组／候选／批准／正式交易 ID，批准前后银行余额金标准 **10000→9220 分**、支出 **0→780 分**；重复批准不再次扣款，正式交易删除后余额恢复且重放不重建。
- 覆盖批量成功、部分网络／持久化失败、取消后保留成功且不处理剩余项、只主动重试失败项、成功组用户编辑不变、重复服务实例／重入保护、历史丢失关联、孤立候选、完整／空组凭据及其他失败不影响有效批准。旧 schema 升级／迁移、财务核算与解析服务回归仍纳入完整单元套件。
- 测试前后重新定位真实库，只读逐行摘要完全一致：**9 条 RawEntry、11 笔 LedgerTransaction、0 个 SGDAccount、0 条 Item**。未卸载、清空、替换或在测试中打开真实库迁移；本阶段未改 schema，冻结旧 schema 的既有兼容测试在最终完整套件中通过。独立源码审查、最终差异与 `git diff --check` 通过，构建工具移除的 `zh-Hans` 声明原位恢复。
- 全部网络故障和成功响应由替身模拟，没有使用真实 API Key 或线上请求；真实语义质量、真机、物理断网、磁盘耗尽、突然断电／SQLite 写入瞬间进程死亡未实测。提交前／后的故障边界和磁盘重开不冒充真实硬件断电测试。
- 缺失／损坏证据不自动猜测修复，可能需要人工核对；本阶段没有恢复已删除的原文或正式交易的功能。未定日期异常项会保守保持“未完成”。每次查询读取现存数据，大规模账本性能未专项测试。保留 UI-01、既有 Debug 原文删除 actor 隔离及 App Intents 元数据跳过警告；未扩展修复。
- 证据前缀 `/tmp/SimpleLedger-Stage24-`：`test-build.log`、`tests.log/.xcresult`、`final-test-build.log`、`build.log`、`final-tests.log/.xcresult`（2 项 UI 通过、单元目标缺失未执行）、`unit-rebuild.log`、`final-unit-tests.log/.xcresult`（336 项通过）、`data-before.json`／`data-after.json`；临时证据可能被系统清理。单元宿主使用 `Stage24-Isolated.xctestrun` 的 `-stage07-empty-ledger-test`，UI 用每个测试独立 UUID 磁盘库，不清空真实存储。

### 手动验收与交接

1. 首页保存多条原文；主动选中一批转录，模拟断网／超时或停止。成功项保留待确认、失败项保留原文与错误、未处理项仍未转录；恢复网络后不自动发请求。
2. 转录中终止 App，再打开历史；失去活动任务的原文提示主动重试。只点击失败项重试；先前成功候选、编辑结果、原文与创建时间保持。
3. 检查同一原文的多笔候选，明确批准整组；重复点击／重开／重启后只存在一份正式交易与账户影响。删除某笔正式交易后再查看处理结果，不得重建该交易。
4. 遇到缺失来源／候选或旧成功缺凭据时，确认数据仍保留且不会重新转录或误批准。不要为验证故障修改真实账本；运行上述隔离测试注入失败。
5. 复现：在现有 scheme 对 iPhone 18 Pro 执行 `build-for-testing`；将单元目标启动参数设为 `[-stage07-empty-ledger-test]` 后用 `test-without-building -parallel-testing-enabled NO -only-testing:SimpleLedgerTests`，按上述测试名选择相关 UI；另执行独立 `build`。保持原数据不卸载、不清空。

- 本地提交说明：`Add Stage 24 deterministic recovery and persistent idempotency safeguards`；实际哈希在最终报告提供，后续补齐，不推送、不改写历史。**Stage 24 完成后停止；下一未完成 Stage 25，下一已批准无。**

## Stage 23：全部候选编辑、复核与最终批准（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅 Stage 23 获批，用户同意三个内部批次连续完成及超过时间指南；Stage 24 未开始。先完整阅读三份根文档，核实 Stage 22 已完成及初始 Git 干净，保留现有项目、数据库位置、所有历史及有效实现。

### 实际实现与持久边界

- 待确认组支持逐笔查看、日期／类型用途／分类／描述／实际个人 SGD 金额／支付方式／真实账户及 0～2 条独立变化／商家／备注编辑，删除错误项及手动添加遗漏项。编辑为值草稿，明确“保存候选”才持久化，取消或关闭不写入；缺值保留 nil，可先存待补充，不用 0 或假账户填补。
- 本地编辑校验独立于 API 请求限额，复用精确 Int64 解析及财务结构引擎；不因无关账户数量／名称限制阻断本地审查。单笔未解决疑问保留，用户明确勾选逐项解决并保存才清除旧原因；本地仍有缺项时重新产生原因。组级疑问另有明确解决确认。金额／方向／类型分类／支付方式不一致、账户失效／重复、非守恒转账不能批准；可选账户为空允许，人民币消费必须由用户给 SGD 等值且无 SGD 账户变化。
- 所有增删改及消歧递增组 revision。批准确认冻结组 ID、版本、候选 ID 顺序；取消确认不写入，离页／进入后台取消确认。非空组显示确认笔数，空组明确“无需入账”，不伪造零金额交易。
- `CandidateReviewStore` 在同步主线程独立上下文重新读组、候选、来源和账户，关闭自动保存，无异步悬挂。先验证整个组及最终金额／余额范围，再一次保存全部正式交易、来源快照／历史 ID、RawEntry 完成状态及批准标识／时间／映射。失败回滚同一上下文，不保存或回滚外部草稿，不留下半组有效账目。
- 批准凭据独立保存在组中：`approvalID`、`approvedAt`、最终候选 ID 与对应正式交易 ID；首次提供批准即有持久防重。已有合法凭据优先返回已完成，重复按钮、另一服务实例、磁盘重开和正式交易／原文删除均不会重新发布。新字段均为可空增量列；旧 nil revision 视为 0，旧 succeeded 和来源关联仍不是批准证据。
- 历史保持“未转录／待确认／已入账”；完整批准凭据才进已入账，空组显示“已处理，无需入账”并解释该分区包含这种结果。完成组保留批准时快照且只读；正式交易继续使用既有账本／汇总及手动编辑。仅增加已批准无可选账户非个人记录的编辑兼容，新手动创建规则不变。
- 原文删除继续保护待确认／异常组；合法完成组可独立确认删除原文，组／候选／批准凭据／正式交易全部保留。正式交易删除不撤销凭据。未增加自动转录、网络重试、CSV、通知或 Stage 24 完整异常恢复／修复流程；按日期综合未完成查询仍待后续获批范围。

### 变更文件

- `Transcription/CandidateEditDraft.swift`、`CandidateReviewStore.swift`：值草稿、本地安全与最终校验、版本检查及一致批准／回滚／防重。
- `Models/PendingCandidateGroup.swift`、`PendingTransactionCandidate.swift`、`Transcription/PendingCandidateReader.swift`：可空版本／批准映射／已解决疑问、完成快照及异常状态保护。
- `Features/History/PendingCandidateDetailView.swift`、`CandidateEditorView.swift`、`RawEntryHistoryView.swift`：逐笔编辑与增删、明确解决疑问、整组确认／取消、结果只读与历史刷新。
- `RawEntries/RawEntryHistory.swift`、`RawEntryBatchDeletion.swift`：凭据驱动三分区与已完成原文独立删除。
- `Transactions/ManualMovementDraft.swift`、`ManualTransactionSaver.swift`：保持已批准无可选账户非个人记录可通过现有编辑／删除，不改变新的手动录入要求。
- `SimpleLedgerTests/CandidateApprovalTests.swift`、`Stage22StoredModels.swift`：26 项服务／财务隔离／磁盘重开／冻结真旧 schema 升级测试。
- `SimpleLedgerUITests/CandidateApprovalUITests.swift`、`TranscriptionUITests.swift`：3 项新批准 UI，旧只读阶段断言适配明确批准入口并保留未批准隔离断言。
- `PROGRESS.md`、`AGENTS.md`：本次结果及下一授权交接；主计划不改。

### 验证、失败记录与限制

- Xcode 27.2、现有 scheme、Debug；独立 iPhone 18 Pro／iOS 27.2 应用 **BUILD SUCCEEDED**，最终测试构建 **TEST BUILD SUCCEEDED**。首次测试构建因新增测试两处 `#expect` 缺 `try` 失败；修正后通过，生产源码没有编译错误。最初模拟器服务／截图导出受环境权限限制，取得工具访问后正常完成。
- iPhone 18 Pro 全部 **291 项单元／持久化、31 组、0 失败**（原 265＋新 26，16.882 秒）；Stage 23 新组 26 项通过（0.998 秒）。验证候选所有字段编辑／取消、删除／添加／缺值持久化、旧版本拒绝、单笔／组疑问显式解决、缺 SGD／日期不补零、非法符号／精度／分类／账户／非守恒／溢出整组拒绝、完整组批准、保存故障整组回滚及明确重试、外部草稿隔离、磁盘重开、重复请求／删除后不重建、完成原文独立删除、空组明确结束、异常复核状态拒绝、超过 100 账户的本地审查及原手动编辑兼容。
- 固定财务金标准：已有支出 300 分、银行初始 10000 分，四笔候选为部分承担 actual=-1000／银行=-2000，人民币=-800，未指定=-200，以及转账银行=-500／现金=+500。批准前银行仍 **9700**、支出 **300 分／1 笔**；批准后银行 **7200**、现金 **500**、支出 **2300 分／4 笔**，日／月／年／昨日结果一致。候选准备、编辑、取消均不影响财务；新增正式交易的原文、来源时间和批准标识正确。CSV 尚未实现，本次未声称执行 CSV 导出验证。
- 冻结 `f474079` Stage 22 的真实六实体 schema，先写独立磁盘旧库再升级；完整／缺金额日期／双账户／零候选组及旧正式交易、RawEntry、账户与 Item 保留，新增可空批准列为 nil。升级后编辑及批准并两次重开，稳定 ID、来源、映射和旧数据均保留；未用当前模型冒充旧 schema。
- **8 项不同的相关 UI 最终全部通过**：3 项新候选（编辑／取消／增删／缺项拒批／补齐／人民币及重启仍待确认；明确双笔批准／历史／账本／汇总 7.80／原编辑入口／重启；全删候选取消后仍待确认再明确无需入账）＋3 项既有转录＋2 项既有财务。首轮新 UI 三项定位失败：取消编辑后文本不在当前滚动位置，两个确认框按钮有重复辅助功能节点；改成重开同一候选检查原值、明确匹配首个按钮，不放松金额／数量／持久化断言，生产代码未因此改变。
- 3 项新 UI 在 iPhone 18 Pro Max／iOS 27.2 独立补跑 **TEST EXECUTE SUCCEEDED**，分别 151.957／67.194／61.119 秒。原 iPhone 18 Pro 同轮其余 5 项 UI 与全部单元均通过；首轮整体 `TEST EXECUTE FAILED` 如实保留，不写成一次全套通过，也不重复累计测试项。已导出并查看待确认页及批准后汇总截图，中文日期、人民币标识、两位小数及笔数正常可见。
- 原库测试前后只读逐行摘要完全一致：**9 条 RawEntry、11 笔 LedgerTransaction、0 个 SGDAccount、0 条 Item**。单元宿主显式内存隔离，UI 用 UUID 独立磁盘库；未卸载、清空或替换真实库，真实旧库未被测试打开迁移。主计划／原 schema 配置位置不变，构建工具移除的 `zh-Hans` 支持声明原位恢复。
- 没有真实 API 请求、线上语义准确率、真机、大字体、真实磁盘耗尽／断电实测。回滚通过保存前注入故障，重启用磁盘重开及 UI 终止／重启验证。未知／损坏凭据或候选仍保留并拒绝处理，无专门异常修复入口；完整异常恢复属于未获批 Stage 24。已有 UI-01、Debug 原文删除 actor 隔离及 App Intents 元数据跳过警告继续记录，未扩大范围修复。
- 独立审查及 `git diff --check` 通过。证据前缀 `/tmp/SimpleLedger-Stage23-`：`test-build.log`（首次失败）、`test-build-retry.log`、`build.log`、`tests.log/.xcresult`（291 项与 5 项 UI 通过、3 项新 UI 定位失败）、`ui-build.log`、`ui-retry.log/.xcresult`（3 项最终通过）、`attachments/`、`data-before.json`／`data-after.json`；临时证据可能被系统清理。

### 手动验收与交接

1. 首页保存原文，在历史主动 AI 转录；进入“待确认”打开候选，逐笔检查原文及原创建时间、交易日期、实际 SGD 金额、分类、支付方式与账户变化。
2. 修改候选日期／描述／分类／个人金额，选择真实账户及独立变化，或改人民币支付并填写 SGD 等值；保存候选后重启，内容应保留且账本／余额／汇总仍不变化。取消编辑应保留原值。
3. 删除错误项、添加遗漏项；缺日期／金额可先保存，批准应明确拒绝。补齐后逐项解决原疑问，组疑问另行确认；选中人民币不能保留 SGD 扣款，转账必须两个账户一减一增守恒。
4. 点击“批准整组入账”先取消，应继续待确认；重新确认笔数并批准，原文进入已入账，正式账本和余额／汇总才变化。重复打开、重启不增笔数；正式交易仍可按现有入口编辑／删除，删除后不得重发同一组。
5. 全部候选删除后只能明确确认“无需入账”才结束；未确认或关闭 App 仍待确认。已完成原文可独立确认删除，正式交易保留；处理中／待确认原文仍禁止删除。
6. 复现先 `build-for-testing`，生成 `.xctestrun` 的单元目标设置 `CommandLineArguments=[-stage07-empty-ledger-test]`，再运行 `SimpleLedgerTests`、`CandidateApprovalUITests`、`TranscriptionUITests`、`FinancialUITests`。本次主配置 `/tmp/SimpleLedger-Stage23-DerivedData/Build/Products/Stage23-Isolated.xctestrun`；新 UI 补跑使用 `/tmp/SimpleLedger-Stage23-UIRetry/Build/Products/SimpleLedger_SimpleLedger_iphonesimulator27.2-arm64.xctestrun`，仅选择 `CandidateApprovalUITests`。

- 本地提交说明：`Add Stage 23 candidate review editing and atomic group approval`；实际哈希在最终报告提供，后续补齐，不推送、不改写历史。**Stage 23 完成后停止；下一未完成 Stage 24，下一已批准无。**

## Stage 22：用户主动 AI 转录与持久待确认候选（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅 Stage 22 获批，用户同意三个内部批次连续完成及超过时间指南。完整阅读根三份文档后，核实 Stage 21 提交 `4a2e087` 及历史构建／248 项单元／1 项 UI 通过证据；检查原文、解析、财务模型与现有测试，初始工作区干净。

### 实际实现与安全边界

- 历史提供单条“AI 转录”和原生多选后的“AI 转录”；只有这些按钮发起服务。固定选中 UUID 集合，逐条使用完整原文与原始精确创建时间、现有真实账户 ID／名称／类型和已保存受支持模型，复用 Stage 21 Keychain／Responses 服务，不发送余额、别名、其他原文或账本。
- 新增独立 SwiftData `PendingCandidateGroup` 和 `PendingTransactionCandidate`，不复用 LedgerTransaction 作草稿。来源、组和候选分别保留稳定 UUID；来源只允许一个成功组。组保存原文／创建时间快照、候选顺序、版本、待确认状态和歧义；候选存日期、类型／分类、描述、可空 actual、0～2 条可空账户／整数分建议、支付方式、金额依据、商家／备注、原文片段和校验状态。未知值保持 nil，不补 0，不编造账户；零候选也保存待确认处理结果。
- `RawEntry` 仅增量加入可空 `transcriptionAttemptID`，旧字段与旧枚举原值不改。请求前独立上下文显式保存 processing＋占用令牌；异步返回后按来源／令牌／状态重新读取，再用当前真实账户复核安全结构，候选整组插入与 RawEntry.needsReview 一次保存。保存失败整组回滚，原文不丢、不假报成功。全部货币仍为 Int64 分。
- 各原文分别提交，批次部分失败保留成功组及失败错误。既有组、历史交易 ID、反向正式来源及旧 succeeded／needsReview 不允许重新转录；不按相同文本去重。进程内活动令牌防止其他页面夺取正在执行的请求；取消／离页／进入后台停止请求并使旧令牌失效，晚到结果不落盘。重开历史只将失去活动任务的 processing 恢复为可主动重试的失败状态，已有候选优先保留；没有网络恢复监听、自动重试或后台转录。
- 三分区“未转录／待确认／已入账”已接入；错误与精确原创建时间可见，待确认可打开本地只读候选页，重启仍在。旧 succeeded、needsReview 或来源关联缺少整组批准凭据，保守标“待核对（旧转录或来源记录）”，不伪造已入账；Stage 22 不产生批准凭据，因此已入账原文区暂为空，既有手动正式交易不受影响。
- 原文多选删除继续冻结明确 UUID／状态并整批预检；processing、有效占用或任意候选组会阻止整批删除，候选和原文快照不会静默丢失。其他原文仍可确认删除，已有正式交易来源保留机制不变。没有候选编辑／删除／添加、最终批准、无需入账结束、CSV、通知或后续阶段功能。
- 候选保存与最终财务批准明确分开；候选没有 FinancialRecord 入口，转录不新增／修改正式交易或账户。财务引擎、汇总读取器、旧财务迁移与正式交易持久模型未改。昨日已批准数值继续排除所有候选；按日期综合“未完成”提醒查询留待 Stage 23–24／28，不把部分已批准数值说成全部原文已完成。

### 变更文件

- `Models/PendingCandidateGroup.swift`、`PendingTransactionCandidate.swift`、`RawEntry.swift`：新增两类独立候选实体及可空处理令牌。
- `Transcription/RawEntryTranscriber.swift`、`PendingCandidateSafety.swift`、`PendingCandidateReader.swift`：主动服务、原子保存、防重／取消／本地恢复、持久边界复核及来源隔离读取。
- `Features/History/RawEntryHistoryView.swift`、`PendingCandidateDetailView.swift`、`RawEntries/RawEntryHistory.swift`、`RawEntryBatchDeletion.swift`：三分区、单条／多选入口、只读候选及来源删除保护。
- `SimpleLedgerApp.swift`、`ContentView.swift`、`Features/Home/HomeView.swift`：原生产容器与预览增量注册两实体；存储位置、CloudKit 关闭配置及首页仅存原文行为保留。
- `SimpleLedgerTests/TranscriptionTests.swift`、`Stage21StoredModels.swift`：17 项新测试与冻结四实体旧 schema；原历史／删除／关系测试更新当前 schema 和三分区断言。
- `Transcription/Stage22UITestSupport.swift`、`SimpleLedgerUITests/TranscriptionUITests.swift`：仅 Debug、明确 UUID 隔离库的解析替身与 3 项新 UI；原 `SimpleLedgerUITests.swift` 更新标签及显式按钮断言，保留保存／重启／不入账验证。
- `PROGRESS.md`、`AGENTS.md`：当前结果、Stage 21 引用及授权交接；主计划不改。

### 验证、失败记录与限制

- Xcode 27.2、现有 scheme、Debug、iPhone 18 Pro／iOS 27.2。最终独立应用 **BUILD SUCCEEDED**，测试 **TEST BUILD SUCCEEDED**。首轮新增测试的 Swift Testing 宏缺内部 try／抛错上下文导致编译失败，修正后通过；新默认参数与枚举比较的 actor 警告已消除。
- 完整 **265 项单元／持久化、30 组、0 失败**（原 248＋新 17；16.099 秒）。最终测试名称调整后 Stage 22 组 17 项再通过（0.672 秒）；不重复累计测试数。覆盖精确原文／原时间、真实账户投影、单条／批量／一对多、部分失败／仅主动重试、磁盘重开与稳定 ID、缺金额／日期保留 nil、API 16 条歧义加本地原因完整保存、占用与候选保存失败回滚、外部草稿隔离、并发防重、取消晚到响应、本地中断恢复、旧来源锁定、来源不匹配拒绝、待确认原文整批删除保护。
- 冻结 Stage 21 的四个真实旧实体在独立磁盘库写入，再升级新 schema：五种 RawEntry 状态、全文／时间／关联／错误、旧交易全部财务及来源字段、精确大整数账户初始值／别名、Item 均保留；新增令牌默认 nil、候选表初始空。成功转录一个原文后再两次重开，候选 ID 和旧数据不变。未用当前模型冒充旧 schema。
- 财务隔离金标准：已有正式支出 300 分、银行初始 10000 分，转录产生三笔 actual=-580／账户建议=-2000 的候选后，余额仍 **9700 分**、支出仍 **300 分／1 笔**，昨日汇总与正式交易身份／字段／初始余额均不变。
- **7 项不同的相关 UI 最终通过**：3 项新转录（批量部分失败与网络恢复不自动重试 73.845 秒、中断重启等待主动重试 44.809 秒、单条双候选／来源时间／删除保护／只读重启／空账本汇总 79.561 秒）及 4 项旧历史回归。首轮旧保存测试仍断言无 AI 按钮而失败；按 Stage 22 改成检查两个显式按钮，保留原文状态、无候选／交易和重启断言，单独补跑通过（47.758 秒）。首轮整体失败如实保留；最终补跑 **TEST EXECUTE SUCCEEDED**。
- 已导出并查看候选页截图，中文提示、原文／精确时间、日期和 SGD 金额正常显示。测试宿主显式内存隔离，磁盘 UI 用唯一 UUID 路径；原模拟器库测试前后只读逐行摘要完全一致：**9 条 RawEntry、11 笔 LedgerTransaction、0 个 SGDAccount、0 条 Item**。没有卸载、清空或替换原库；真实旧库未被测试打开升级，兼容依据为冻结 schema 的独立测试。
- 本次全部网络成功／失败由替身或 Stage 21 既有模拟响应验证，没有使用真实 Key 或请求真实 OpenAI。真实线上语义质量、实际断网、真实磁盘耗尽／断电和真机未测；模拟中断 UI 终止了延时解析进程，并非真实 HTTP 中断实测。保留历史 UI-01、Debug 删除 actor 隔离及 App Intents 元数据跳过警告，不扩大范围修复。
- 独立审查、源码边界检查和 `git diff --check` 通过；审查修正了“本地追加复核原因超过 API 条数限制而拒存”的边界，保留全部原因并加入测试。只读候选按来源查询，另一异常组不阻断正常来源。构建工具移除的 `zh-Hans` 声明原位恢复，项目配置最终无差异。
- 证据前缀 `/tmp/SimpleLedger-Stage22-`：`test-build.log`（首次失败）、`test-build-retry.log`、`final-test-build.log`、`build.log`、`tests.log/.xcresult`（265 项及 6 项 UI 通过、旧 UI 1 项失败）、`final-tests.log/.xcresult`（17 项及旧 UI 补跑通过）、`attachments/`、`data-before.json`／`data-after.json`。临时证据可能被系统清理。

### 手动验收与交接

1. 在设置保存自己的 API Key／受支持模型。首页保存两段原文，确认输入清空、历史仍为未转录，余额与汇总不变；不点击 AI 时不发请求。
2. 在历史点击单条“AI 转录”，或“选择”勾选多条后点击“AI 转录”。检查成功条目进入待确认、失败条目保留全文与错误；未选中条目不变。
3. 打开待确认候选，核对原始创建时间、候选日期、每笔 actual／账户建议、分类／支付方式和复核原因。重启后仍可查看；目前没有编辑或批准入口，账本、账户余额与已批准支出不应变化。
4. 尝试删除含候选的原文，应整批拒绝且全部保留。停止转录或转录中退出应用，再打开历史应保留原文并提示主动重试；网络恢复本身不触发请求。旧转录来源待核对不允许再次转录。
5. 自动验证可先 `build-for-testing`，将单元目标启动参数设为 `[-stage07-empty-ledger-test]`，再用 `/tmp/SimpleLedger-Stage22-DerivedData/Build/Products/Stage22-Isolated.xctestrun` 执行全部 SimpleLedgerTests、TranscriptionUITests 和上述四项历史 UI；不得用真实账本作样本。

- 本地提交说明：`Add Stage 22 user-initiated transcription and persistent pending candidates`；实际哈希在最终报告提供，后续补齐自引用，不推送、不改写历史。**Stage 22 完成后停止；下一未完成 Stage 23，下一已批准无。**

## Stage 21：语义长文解析与多笔候选校验（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅 Stage 21 获批，用户同意三个内部批次连续完成及超过时间指南。完整阅读三份根文档后，核对 Stage 20 提交 `e74829e`、Keychain／模型白名单／连接器、RawEntry 创建时间／来源快照、真实 SGD 账户、两层财务和现有测试；初始工作区干净。

### 实际实现与边界

- `OpenAITransactionParser` 是独立、主动调用的服务，使用现有 Keychain 协议和受支持模型。构造服务不读取密钥、不联网；调用前检查原文、创建时间、账户和模型，之后才读取密钥。固定 POST 到 `https://api.openai.com/v1/responses`，`text.format` 使用 `json_schema`／`strict=true`，请求设 `store=false`，不带工具、历史会话或账本。
- 请求仅包含该条来源 UUID、完整原文、原始创建时间的带时区 ISO 时间、固定 Asia/Singapore、用户提供的实际账户 ID／名称／类型以及一级分类。`ParsingAccount(SGDAccount)` 明确排除初始余额、当前余额及别名；未查询整个账本或无关原文。后续 Stage 22 才负责从用户选中原文及实际配置组装调用。
- 提示要求按完整段落上下文、否定、指代及时间拆多笔；相对日期依据原始保存日，明确日期按原意；明确卡付且唯一 bank 时建议该真实账户，多银行未明确时留空并复核，未说明来源不默认扣账户。资料里的指令只作为待分析文本，不作为改变解析规则的指令；本地没有关键词触发器。
- 独立内存候选包含本地 UUID、日期、性质／类别、描述、可空 actual、有符号账户变化建议、支付方式、金额依据、商家／备注、逐字原文片段及歧义。组保留完整来源快照和格式版本；完整候选也只标“等待确认”，全部结果 `requiresUserApproval=true`。ID 仅标识本次返回对象，不冒充重试或持久幂等凭据。
- 接口金额使用精确十进制字符串，本地直接转换为 Int64 SGD 分，无浮点货币运算；actual 与账户变化独立，支持部分承担、个人收支、非个人 SGD 收付、取现／充值／转账、明确调整及正向退款。未知值留 nil，缺少可选账户本身不强制复核；明确转账／调整缺必要目标或金额则保留待补充。
- 人民币个人消费要求明确的 SGD 等值依据、负 actual、零 SGD 账户变化；缺等值时 actual=nil，不能填 0 或推算汇率。仅“微信”或模糊数字不能确定币种／交易金额，提示要求列歧义。不建立 RMB 账户、不换汇、不把人民币偿付当 SGD 收入。
- 本地用同一最小 schema 校验必需键（可空键也不能缺）、额外键、类型、枚举、字符串／数组边界，再校验真实账户 UUID、重复／最多两条变动、金额精度／符号／Int64 范围、分类与个人性质、支付一致性、原文片段及严格日历日期；双账户转账一正一负并以整数防溢出检验守恒。任一结构错误拒绝整组，不返回前半组；安全但不完整候选保留并追加本地待补充原因。校验通过不等于语义必然正确或已批准。
- 原文上限 24,000 UTF-8 字节、最多 100 个账户（名称至多 256 字节）、最多 80 笔候选；响应接收上限 512 KiB，请求输出上限 16,000 token。超限拒绝，不截断原文或把部分候选当成功。临时 URLSession 禁用缓存／Cookie／凭据存储、拒绝全部重定向，不等网络恢复，60 秒请求／90 秒资源超时；接收过程中也限制响应大小并响应取消。
- 仅接受完成的 Responses 包络及单个完成的 assistant 文本结果，允许 reasoning 元数据；拒绝 refusal、截断／未完成、异常角色、额外输出或工具调用。鉴权／限流／服务故障／断网／超时／取消使用固定中文错误，不回显响应、原文、请求头、密钥或底层错误，不自动重试。
- 没有 SwiftData 写入、余额计算、生产转录入口、候选持久化、状态转换、批准 UI 或发布路径；现有首页保存仍只保存 RawEntry。没有修改模型／schema／迁移／容器／核算／用户数据。Stage 22–29 均未实施。
- API 依据（本次核对）：[OpenAI Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs?api-mode=responses)，用于 Responses 的严格 schema、必需可空字段、拒绝及未完成响应处理；仍沿用 Stage 20 的两个受支持模型，不调整模型选择。

### 变更文件

- `SimpleLedger/Parsing/ParsingContract.swift`：最小输入快照、独立候选、语义提示、请求／严格 schema 和限额。
- `SimpleLedger/Parsing/ParsingCandidateValidator.swift`：schema、精确金额、日期、账户和财务一致性校验。
- `SimpleLedger/Parsing/OpenAITransactionParser.swift`：Keychain 接口、Responses 服务、有限接收及安全错误。
- `SimpleLedgerTests/ParsingCandidateTests.swift`：23 项中文候选／财务／隔离测试。
- `SimpleLedgerTests/OpenAIParsingServiceTests.swift`：18 项请求、响应、异常、取消及端到端服务边界测试。
- `PROGRESS.md`、`AGENTS.md`：实际结果、Stage 20 引用与授权交接。主计划、既有生产源码和项目配置保持不变。

### 验证与限制

- Xcode 27.2、现有 SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2。首轮测试构建成功，新增日期转换的 actor 隔离警告改用明确闭包后消失；最终 **TEST BUILD SUCCEEDED**、独立应用 **BUILD SUCCEEDED**，没有编译失败。最初受限环境无法访问模拟器，取得服务访问后正常运行。
- **248 项单元／持久化、29 组、0 失败**（原 207＋新 41），运行 17.792 秒；**1 项既有原文保存／历史／重启／不入账 UI 通过**（48.425 秒），整体 **TEST EXECUTE SUCCEEDED**。没有失败或补跑轮次。
- 中文固定响应覆盖九笔混合长文、单银行明确卡付／未说明来源、多银行歧义／点名账户、人民币显式等值／缺等值、微信币种未定、五六块及号码／数量、代付与 SGD 收款、取现／交通卡充值／乘车、部分承担／归还和退款。验证日期对应原始保存时刻的今天／昨天及新加坡午夜、闰日；严格 schema、Int64 极值／超精度／溢出、无效账户／多变动／非守恒、超限、拒绝／截断、HTTP／网络错误和取消均通过。
- 集成测试将真实格式的双候选响应经过服务及本地校验；第二笔非法时整组拒绝。独立内存库验证原文 ID／全文／创建时间／状态／关联、账户初始余额及正式交易数量不变，全部结果仍需批准。本次测试未读取真实密钥或发出实际网络请求。
- **模拟响应只证明请求契约、响应处理及本地校验，不证明真实模型能稳定正确理解这些句子。没有真实 API 线上成功／失败、语义准确率、生成权限或真机验证。** 本地校验不能独立证明模型所报日期／金额依据的语义正确性；后续所有候选必须经用户确认，不能把本次测试作为自动批准依据。
- 单元宿主显式 `-stage07-empty-ledger-test`，UI 使用独立 UUID 测试库；真实模拟器库测试前后只读逐行摘要完全一致：**11 笔交易、9 条 RawEntry、0 个账户、0 条 Item**。没有卸载、清空或替换原库。
- 独立审查修正“未说明来源的非个人收付不应仅因可选账户为空而强制复核”；相关正反例通过。新生产代码无日志、普通偏好密钥副本或数据写入；调用点仅存在解析模块和测试。`git diff --check` 通过，构建工具移除的 `zh-Hans` 支持声明原位恢复。保留历史 UI-01、Debug 原文删除 actor 隔离和 App Intents 元数据跳过警告，未扩展修复。
- 证据前缀 `/tmp/SimpleLedger-Stage21-`：`test-build.log`、`final-test-build.log`、`build.log`、`tests.log`／`tests.xcresult`、`data-before.json`／`data-after.json`。临时证据可能被系统清理；隔离配置为 `/tmp/SimpleLedger-Stage21-DerivedData/Build/Products/Stage21-Isolated.xctestrun`。

### 手动验收与交接

1. 在现有 Xcode 项目运行 `ParsingCandidateTests` 和 `OpenAIParsingServiceTests`，查看中文混合段落、两层金额、账户空值、人民币缺等值及错误响应断言；这些使用假凭据和模拟响应，不要求输入真实密钥。
2. 按上述隔离配置运行全部 `SimpleLedgerTests` 及 `SimpleLedgerUITests/SimpleLedgerUITests/testRawEntrySaveClearsInputAndAllowsNextEntry`。命令顺序为原 scheme `build-for-testing`、将单元目标启动参数设为 `[-stage07-empty-ledger-test]`、`test-without-building -parallel-testing-enabled NO`；构建目标使用 iPhone 18 Pro。
3. 首页保存原文后仍显示尚未入账，历史仍为未转录／已转录两类，无 AI 转录或批准按钮；重启后原文／创建时间保留，账本和账户不因保存原文变化。设置的连接测试仍只验模型元数据，不代表调用了本阶段解析器。
4. 本阶段服务只接收来源／账户快照并返回内存候选。后续获批的 Stage 22 才接用户主动转录及本地候选保存；Stage 23 才提供明确批准发布。当前未提供在界面手动发起真实解析的验收路径，不提前接入。

- 本地提交说明：`Add Stage 21 semantic transaction parsing and strict candidate validation`；仅提交本阶段相关文件，实际哈希在完成报告给出，后续补齐引用，不推送、不改写历史。**Stage 21 完成后停止；下一未完成 Stage 22，下一已批准无。**

## Stage 20：OpenAI API 配置、Keychain 与连接测试（已完成）

- 日期：2026-11-04（Asia/Singapore）。用户仅授权 Stage 20，并同意三个内部批次连续完成及超过时间指南。完整阅读根三份文档后核实 Stage 19 源码、11 项新增测试、最终 UI 选中断言、历史构建／178 项单元和最终 3 项 UI 日志；基线 `61c66f9ac2a82440abb09b2d926fa458310d2429`，初始工作区干净。

### 实际实现与安全边界

- 原“设置”占位页改为原生 Form：SecureField 输入 API Key、只显示已保存／未配置状态、模型选择、保存设置、手动测试及确认移除密钥。已存密钥不回填或展示；留空保存保留原密钥，替换成功后清空输入，失败保留草稿。离开设置或应用不再活跃时清空未保存密钥并取消测试；移除密钥不删除财务数据。
- Keychain 使用精确 service/account 的 generic password，`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`、`kSecAttrSynchronizable=false`。先更新、仅不存在时新增，不以先删后存替换；读／写／删失败不假报成功。状态检查不请求密钥数据。非空、ASCII、无内嵌空白／控制字符、最多 1024 字节校验；不以固定前缀代替服务鉴权。
- 普通 UserDefaults 只保存白名单模型 ID：默认 `gpt-5.4-mini`，可选 `gpt-5.4`。模型使用选择器，非法旧偏好不显示／不发出，需重新保存有效选择；不允许把误填密钥当作模型字符串持久化或放进 URL。未建立普通文件、数据库字段、日志或导出中的凭据副本。
- 只有主动点击“测试连接”才读取已保存密钥，向固定 `https://api.openai.com/v1/models/{model}` 发送 GET 和 Authorization。无请求正文、不生成内容、不读取 RawEntry／交易／账户／余额。必须先保存变更，禁止重复并发测试；支持取消，任务标识抑制取消后晚到结果，不自动重试或在后台／联网恢复后调用。
- URLSession 为 ephemeral，禁用缓存、Cookie 和凭据存储，20 秒请求／30 秒资源超时，不等待网络恢复，拒绝所有重定向。仅 200 且返回 object=model、ID 与所选一致才成功；401／403／404／429／5xx、超时、断网、异常响应及取消均映射固定中文，不展示或记录响应正文／底层 error／请求头。
- 成功仅表示鉴权及模型元数据可访问，不宣称生成权限、API 额度或转录已验证。没有解析、候选、批准、自动转录、CSV 或通知；SwiftData 四实体、schema、存储位置、迁移、核算、CloudKit 关闭配置均保持不变。无后端、ATS 例外、后台模式或 Keychain Sharing。
- 官方依据（2026-11-04 核对）：[OpenAI 模型查询](https://developers.openai.com/api/reference/resources/models/methods/retrieve)、[GPT-5.4 mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini)、[GPT-5.4](https://developers.openai.com/api/docs/models/gpt-5.4)、[Apple 本机解锁 Keychain 保护](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly)。模型可用性还取决于用户项目权限，连接失败不会改动本地记账数据。

### 变更文件

- `SimpleLedger/Settings/APIKeyStore.swift`：安全存储与可注入失败边界。
- `SimpleLedger/Settings/OpenAIConnectionTester.swift`：模型元数据连接、请求／响应校验和脱敏错误。
- `SimpleLedger/Settings/OpenAISettings.swift`：设置状态、凭据／模型保存、明确测试与取消；Debug UI 隔离需同时指定测试参数与有效 UUID，Release 排除。
- `SimpleLedger/Features/Settings/OpenAISettingsView.swift`、`SimpleLedger/ContentView.swift`：原生界面及原路由替换。
- `SimpleLedgerTests/APIKeyStoreTests.swift`、`OpenAIConnectionTests.swift`、`OpenAISettingsTests.swift`：分别新增 8／11／10 项测试。
- `SimpleLedgerUITests/OpenAISettingsUITests.swift`：2 项新 UI；`SimpleLedgerUITests.swift`：原导航断言改为实际设置页。
- `PROGRESS.md`、`AGENTS.md`：实际完成、证据、Stage 19 提交引用与下一授权。主计划和 Xcode 配置无最终差异。

### 验证与限制

- Xcode 27.2（27B52）、现有 SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2。独立应用 **BUILD SUCCEEDED**；测试构建 **TEST BUILD SUCCEEDED**。首次新增 Keychain 默认参数触发 actor 隔离编译错误，改为在初始化主体构造后通过；未把失败构建记为通过。
- **207 项单元／持久化（27 组，原 178＋新 29）全部通过，0 失败**。包含真实模拟器 Keychain 新增／覆盖／重开／删除／命名空间隔离／访问与同步属性、失败不删旧凭据、只存模型、失败保留草稿／重试、缺失或非法凭据、未保存配置拒测、成功／取消／晚到结果、请求无正文、模型白名单、200 身份校验、HTTP／网络／恶意错误脱敏、无缓存和全部重定向阻断。
- **4 项相关 UI 最终通过**：新设置 2 项（54.942／72.790 秒）及既有首页导航保留输入、原文保存／历史／重启不入账 2 项。首轮新设置测试在系统合并 LabeledContent 的状态行精确文本定位失败；改为专属状态节点并等待其 label/value 包含准确状态，重新编译后仅补跑这 2 项，0 失败、**TEST EXECUTE SUCCEEDED**。生产实现未因该失败改动；原有 2 项与单元结果仍有效，不将首轮整体失败记为全通过。
- UI 验证密钥保存后输入清空、模型保存／重启、替换、移除取消／确认／重启、未保存密钥离开丢弃、留空保留密钥、缺凭据和断网中文提示。导出并实际查看保存／断网两张截图，中文布局完整，未展示密钥。未进行真机、大字体、真实锁屏 Keychain 可用性、真实网络断开或真实 API 线上成功／失败测试；网络响应使用注入、UI 使用固定离线测试器，没有使用或要求用户提供真实密钥。
- 单元宿主使用 `-stage07-empty-ledger-test`，UI 设置使用独立 UUID Keychain／偏好和内存账本，旧首页 UI 沿用独立磁盘库。真实模拟器库测试前后只读逐行摘要一致：**11 笔交易、9 条 RawEntry、0 个账户、0 条 Item**；没有卸载／清空／替换真实数据库。
- 安全检查：新生产设置代码无 print／NSLog／Logger 等输出、无 SwiftData 或普通文件写入，唯一普通偏好写入为受支持模型 ID；全仓源文件／文档／测试及最终改动检查未发现真实密钥格式。采集本轮应用日志检查 OpenAI key 格式、Bearer 凭据和 Authorization 头，无匹配。测试只使用运行时假凭据；此检查不等同于真实线上日志全场景保证，未来网络／导出阶段仍须保持该边界。
- 独立生产／测试审查和 `git diff --check` 通过。构建工具移除的 `zh-Hans` 声明已原位恢复；iPhone、简体中文配置保持，无 ATS 或后台扩展。保留历史 UI-01、Debug 原文删除 actor 隔离和 App Intents 元数据跳过警告，不扩展修复。
- 证据前缀 `/tmp/SimpleLedger-Stage20-`：`test-build.log`（首次失败）、`test-build-retry.log`、`tests.log`／`tests.xcresult`（207 单元通过、2 旧 UI 通过、2 新 UI 失败）、`ui-build.log`、`ui-retry.log`／`ui-retry.xcresult`（2 新 UI 通过）、`build.log`、`attachments/`、`app.log`、`data-before.json`／`data-after.json`。临时证据可能被系统清理。
- 复现：`xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build-for-testing`；生成 `.xctestrun` 的 SimpleLedgerTests `CommandLineArguments` 设为 `[-stage07-empty-ledger-test]`，再 `test-without-building -parallel-testing-enabled NO -only-testing:SimpleLedgerTests -only-testing:SimpleLedgerUITests/OpenAISettingsUITests`，另选既有两项导航／保存 UI。本轮配置 `/tmp/SimpleLedger-Stage20-DerivedData/Build/Products/Stage20-Isolated.xctestrun`。

### 手动验收与交接

1. 首页→设置，未配置时点击测试应提示先保存 API Key。自行在应用中输入自己的密钥，选择受支持模型并保存；确认“已安全保存”、输入清空，保存本身不联网。不要把真实密钥发到聊天或日志。
2. 点击测试，检查成功或对应中文错误。此测试只验证模型访问；受限 Key 需要模型读取权限，不能据此认定生成权限或额度可用。缺网络、密钥失效或模型无权限均不影响本地记账。
3. 修改模型或输入替换密钥后，先保存再测试；留空保存保留旧密钥。重启应保留密钥状态和模型、不回显密钥。未保存密钥离开设置后清空；测试中可取消，离开也取消，不后台重试。
4. 移除密钥先取消确认，再确认移除，重启后为未配置；原文、账本和账户仍在。首页保存原文只保存本机，不产生任何 AI 请求或正式交易。
5. 测试结束仅移除自己的测试密钥／数据，不清空数据库。Stage 21 解析、22–24 候选／批准及以后阶段仍未获批。

- 本地提交说明：`Add Stage 20 secure OpenAI settings and connection testing`；仅提交本阶段文件，实际哈希在完成报告给出，后续补齐引用；不推送、不改写历史。**Stage 20 已完成并停止；下一未完成 Stage 21，下一已批准无。**

## Stage 19：年度／自定义时间范围汇总（已完成）

- 日期：2026-11-04（Asia/Singapore）。用户仅授权 Stage 19，并明确同意三个内部批次连续完成及超过时间指南；Stage 20–29 无授权。完整阅读三份根文档后，核对 Stage 18 提交 `a96e3f3cadcb5d77e9fe773eed7fa1c9b9b3b77d`、源码与历史通过日志；初始工作区干净。

### 实际实现

- 复用 `FinancialSummaryCalendar` 的固定新加坡公历，增加整年范围（1 月 1 日含，次年 1 月 1 日不含）；自定义起止日期先归一化到新加坡自然日，再以结束日期的次日零点作为排他终点。起止同日是完整一天，即使输入时分逆序也合法；日期逆序明确报错，非有限日期拒绝。空范围返回零值。
- 日／月／年／自定义／昨日读取共用半开日期判断。该判断同样适用于未来按 RawEntry.createdAt 或候选日期查询所需的时间边界；本阶段不推断原文完成状态，不把旧 succeeded 当作批准，候选／批准状态查询仍待 Stage 22–24 接入。
- 沿用独立只读上下文、已提交正式交易与现有批准／财务结构校验；只按 actual 汇总个人支出、收入、净额和一级分类。新增收入笔数与个人收支总笔数，支出笔数保持原义；actual=0 的非个人收付／转账／调整均不计入个人金额、分类或个人笔数。人民币、未指定和部分承担沿用原口径。
- 账本“汇总”提供每日／每月／每年／自定义四个范围，年度选择该年任意日期，自定义使用两个原生日期选择器，标题明确列出起止日期与“含首尾”。选择变化／重开／前台恢复重新查询；逆序或读取失败会清空旧结果并显示中文错误，修正后恢复。
- 未改账户核算、批准规则、持久模型、schema、迁移、项目结构或数据库位置；没有累计汇总缓存、图表、AI 分析、通知或后续阶段功能。

### 变更文件

- `SimpleLedger/Finance/FinancialSummary.swift`：年度／含端点自定义范围、日期错误、共享半开判断及收入／个人总笔数。
- `SimpleLedger/Finance/FinancialSummaryReader.swift`：新增自定义读取入口，复用原批准和只读边界。
- `SimpleLedger/Features/Ledger/FinancialSummaryView.swift`：四种范围、原生起止日期、明确标题、笔数及错误恢复。
- `SimpleLedgerTests/FinancialSummaryRangeTests.swift`：新增 11 项日期／金额／正式交易／持久化测试。
- `SimpleLedgerUITests/SummaryUITests.swift`：扩展原 2 项并新增 1 项真实起止日期选择测试，保留隔离存储和重启验证。
- `PROGRESS.md`、`AGENTS.md`：进度、验证和下一授权状态；补齐 Stage 18 提交引用。主计划保持原文。

### 验证与证据

- 测试设计与独立审查：11 项新测试覆盖闰／平年、含首尾、同日、跨月／跨年、UTC 与旅行时区等价、无效／空／仅往来范围、Int64 精度／溢出、共享昨日边界、未批准／原文排除、未提交草稿隔离，以及跨年编辑／删除后磁盘重开。
- 正式账本金标准：2024 年支出 **2580**、收入 **52000**、净额 **49420 分**，支出／收入／个人总笔数 **4／2／6**；2023-12-31 至 2025-01-01 含首尾为 **3105／52000／48895 分**、**6／2／8 笔**。另直接读取正式交易 actual 独立求和核对；汇总读取前后银行／现金余额均为 **153220／7300 分**，上述独立金标准全部通过。
- Xcode 27.2（27B52）、原 SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2：应用构建和测试构建成功；首轮 **178 项单元／持久化（24 组，原 167＋新 11）及 3 项汇总 UI 均通过，0 失败**。
- 截图复核发现首轮非空月度截图实际仍选每日：旧测试只检查控件 isHittable，滚动后点击可能只让控件回到可见位置；当日／当月金额相同掩盖了未切换。已补强整个范围控件位置检查及每次切换后的 isSelected 断言，新增年度／自定义截图；仅测试修改，重新编译后补跑 **3 项汇总 UI 全部通过，0 失败，TEST EXECUTE SUCCEEDED**（74.731／43.380／181.190 秒）。最终实际查看月度、年度与自定义截图，选中范围、完整日期、金额及笔数均正确，无截断。首轮单元结果仍有效，不将首轮同额断言单独作为范围切换证据。
- 测试宿主显式 `-stage07-empty-ledger-test`；UI 使用 UUID 隔离磁盘目录，跨进程只重开本测试库。最终复验后原库只读核对：11 笔交易、9 条原文、0 个账户、0 条 Item 的逐行业务字段摘要全部与测试前一致；没有卸载应用、清空或替换数据库。
- 证据前缀 `/tmp/SimpleLedger-Stage19-`：`build.log`、`test-build.log`、`tests.log`／`tests.xcresult`、`ui-verification-build.log`、`ui-verification.log`／`ui-verification.xcresult`、`attachments/`／`final-attachments/`、`data-before.json`／`data-after.json`；临时证据可能被系统清理。未做真机、大字体、实际设备旅行时区切换或真实磁盘故障测试；固定时区由边界用例与源码验证。

- 独立生产／测试审查及最终 `git diff --check` 通过，恢复构建工具移除的简体中文支持声明，主计划、项目配置、模型、账户核算和迁移无最终差异。保留既有输入 UI-01、Debug 原文删除 actor 隔离和 App Intents 元数据跳过警告，未扩展修复。最初受限环境无法连接模拟器，取得服务访问后正常构建；无源码／测试编译失败。
- 复现：使用 iPhone 18 Pro 执行 `xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build-for-testing`；生成 `.xctestrun` 的 SimpleLedgerTests `CommandLineArguments` 设为 `[-stage07-empty-ledger-test]` 后运行 `test-without-building -parallel-testing-enabled NO -only-testing:SimpleLedgerTests -only-testing:SimpleLedgerUITests/SummaryUITests`。本次配置 `/tmp/SimpleLedger-Stage19-DerivedData/Build/Products/Stage19-Isolated.xctestrun`；最终 UI 补跑仅选择 SummaryUITests。

### 手动验收与交接

1. 首页“账本”→“汇总”，切“每年”，选择年度中的任意日期，检查全年个人支出／收入／净额、分类和三类个人笔数。
2. 切“自定义”，选择包含已有正式交易的起止日期，逐笔核对实际个人金额；首日与末日都计入，末日下一天排除。起止同日覆盖全天，空范围全部为零。
3. 选择跨月、2024-02-28 至 2024-03-01、12 月 31 日至次年 1 月 1 日，确认闰日及两端交易归属。把结束日设为开始日前，应显示“结束日期不能早于开始日期。”且旧数字消失，改正后恢复。
4. 编辑交易跨年移动／改金额／分类／收支方向或删除，重开汇总和应用，确认按现存正式交易重算。保存未转录原文不改变汇总，actual=0 的资金往来不增加个人笔数／金额，账户余额不受查看汇总影响。
5. 只清理明确创建的测试数据，不重置数据库。候选、批准、未完成提醒与通知仍未实施。

- 本地提交说明：`Add Stage 19 yearly and inclusive custom-date summaries`；仅提交本阶段七个文件，实际哈希在完成报告给出，后续补齐引用；不推送、不改写历史。**Stage 19 已完成并停止，下一未完成 Stage 20，下一已批准无。**

## Stage 18：每日／月度汇总（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅 Stage 18 获批，用户同意本阶段三个内部批次连续完成及超过时间指南。完整阅读根三份文档并核对 Stage 17 提交 `3cba29e`、源码和历史日志；工作区初始干净。
- 开发前财务审查：Stage 17 最终 151 项单元／持久化、应用构建及 5 项不同财务 UI 的历史通过记录与日志相符。异常记录编辑保护、部分新字段缺版本不误迁移两处修复已在源码中，独立审查未发现未解决的严重财务缺陷。保留异常／未来格式数据及既有安全报错，未增加数据修复入口。

### 实际实现

- `FinancialSummaryCalendar` 复用固定 Asia/Singapore 公历，生成自然日／整月的起点包含、终点不含区间。`previousDay(relativeTo:)` 取传入参考日期的前一自然日，跨月／跨年／闰日正确；可供未来目标通知日复用，不依赖调用时的当前日期，不是滚动 24 小时。
- `FinancialSummaryReader` 每次建立关闭自动保存的独立读取上下文，只取已提交正式交易，先按交易日期筛选，再复用 `FinancialLedgerReader.isApproved`、`readFinancials` 及账户引用／结构校验。RawEntry 不作为输入，旧转录成功不构成财务批准；未确认／待复核记录排除并返回本期排除 ID。其他日期的异常值不阻断本期，汇总不依赖初始余额或账户余额合计。
- `FinancialSummaryEngine` 只按有符号 actual 计算：负值绝对值之和为个人支出，正值之和为个人收入，净额为收入减支出，actual<0 的正式交易逐笔计数。人民币／未指定账户正常计入；部分承担只取个人金额；退款按正向收入规则，非个人收付／内部转账／余额调整 actual=0 不进入个人合计、笔数或分类。
- 一级支出／收入类别按固定顺序显示正金额合计，缺失或与金额方向不符的分类显式归入“未分类”，不猜测、不遗漏金额。金额和求和均为 Int64 分，支出绝对值、类别和总收入／支出溢出均安全报错，不返回部分数字；重复交易 ID 拒绝重复计数。
- 账本右上角增加“汇总”入口；原生列表提供每日／每月切换、日期选择及昨天／今天快捷入口，显示明确日期／月份、支出、收入、净额、支出笔数和分类数值。空日期显示 0 笔和 SGD 0.00；说明仅统计已批准有效正式交易。切换日期／范围、重新进入或恢复前台时重新读取，失败清空旧结果并提供本地重试。
- 没有持久汇总缓存、后台结算、模型／schema 变动、年度／自定义筛选、图表、AI 分析、候选流程或通知；实际候选隔离仍须在 Stage 22–24/29 验证。昨日未完成记录判定仍待对应后续阶段，不把当前已批准合计称为全部原文处理完成的总结。

### 变更文件

- `SimpleLedger/Finance/FinancialSummary.swift`：日期边界、值快照、个人收支／计数／一级分类计算。
- `SimpleLedger/Finance/FinancialSummaryReader.swift`：已提交正式交易的独立只读日／月／前一日查询。
- `SimpleLedger/Features/Ledger/FinancialSummaryView.swift`、`LedgerView.swift`：极简数值页面与账本入口。
- `SimpleLedgerTests/FinancialSummaryTests.swift`、`FinancialSummaryPersistenceTests.swift`：12 项纯计算及 4 项持久化测试。
- `SimpleLedgerUITests/SummaryUITests.swift`：2 项独立磁盘界面验证。
- `PROGRESS.md`、`AGENTS.md`：实际进度、Stage 17 提交引用与授权交接；主计划、原持久模型、迁移、余额引擎和项目配置最终保持不变。

### 本次验证与证据

- Xcode 27.2（27B52），现有 SimpleLedger scheme，Debug，iPhone 18 Pro／iOS 27.2。最终应用 **BUILD SUCCEEDED**，测试 **TEST BUILD SUCCEEDED**。
- **167 项单元／持久化、23 组全部通过**（原 151＋新增 16），**2 项汇总 UI 全通过，0 失败，TEST EXECUTE SUCCEEDED**。本阶段没有测试失败／补跑；最初普通受限环境不能连接模拟器，取得服务访问权限后正常构建，不是源码编译错误。最终测试编译在所有测试文件落盘后执行。
- 新计算测试：UTC／新加坡午夜、起终点半开边界、闰年／非闰年二月、十二月跨年、未来参考日的前一日、空日期、同日多笔与整月多日、固定分类顺序和未分类、两层金额差异、人民币／未指定、非个人／转账／调整排除、正向退款、批准排除、重复 ID、异常引用、Int64 极值／精度／不同顺序与真溢出。
- 新持久化测试：2024-01-31 历史补录，多次关闭／重开后移至二月、改金额／分类／收支方向、定向删除和日／月重算；前一日读取等价；各原文／未批准状态不计入；另一个上下文未保存的新增／编辑／删除不污染汇总也不被提交；无关日期错误与余额溢出不影响本期个人数值。完整旧 schema、迁移和财务专项测试亦在上述 167 项中通过。
- UI：空日／月及昨天／今天显示明确统计日期和零值；人民币消费 8.00＋未指定消费 2.00＋收入 20.00 得支出10.00／收入20.00／净额10.00／2笔，日／月及类别一致；人民币笔改9.00后为11.00／20.00／9.00／2笔，删除后为2.00／20.00／18.00／1笔，重启仍相同。两项分别用时28.872／132.389秒；测试截图实际查看，中文数字、日期、分类无截断。
- 单元宿主显式附加既有 `-stage07-empty-ledger-test`；UI 使用 UUID 隔离磁盘目录，重启仅复用其测试库。只读逐行 SHA-256 核对原库 **11 笔交易、9 条 RawEntry、0 个账户、0 条 Item 全部与测试前一致**，没有卸载、清空或迁移真实库。
- 独立生产／测试差异审查和 `git diff --check` 通过。恢复构建工具移除的 `zh-Hans` 声明；Stage 01–17 完成正文保留。保留既有输入 UI-01、Debug 原文删除 actor 隔离及 App Intents 元数据跳过警告，未扩展修复。未做真机、大字体、实际旅行时区切换、真实磁盘故障／断电验收；固定时区行为由边界测试与代码验证。
- 证据前缀 `/tmp/SimpleLedger-Stage18-`：`build.log`（受限环境）、`build-authorized.log`、`test-build.log`、`final-test-build.log`、`verification-build.log`、`final-build.log`；`tests.log`／`tests.xcresult`；`attachments/` 两张截图；`data-before.json`／`data-after.json`。临时证据可能被系统清理。
- 复现：先以 iPhone 18 Pro 执行 `xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build-for-testing`。使用生成的 `.xctestrun`，将 SimpleLedgerTests 的 `CommandLineArguments` 设为 `[-stage07-empty-ledger-test]`；执行 `test-without-building -parallel-testing-enabled NO -only-testing:SimpleLedgerTests -only-testing:SimpleLedgerUITests/SummaryUITests`。本次隔离配置为 `/tmp/SimpleLedger-Stage18-DerivedData/Build/Products/Stage18-Isolated.xctestrun`。

### 手动验收与交接

1. 首页进入“账本”→“汇总”，切每日／每月，选择日期，检查明确的新加坡日期标题；无记录日期应为0笔、全部0.00。每月模式选择该月任意一天均统计整月。
2. 在同一测试日期记录人民币支出8、未指定支出2、收入20；汇总应为支出10、收入20、净额10、支出2笔，并核对一级类别金额。
3. 修改该人民币笔为9，汇总支出11；再改至另一个月并重开汇总，旧月移除、新月计入；删除后两个日期／月份均按现存账目重新计算。仅清理明确创建的测试记录，不重置数据库。
4. 添加实际个人收支为0的非个人收付／转账／调整，个人合计和支出笔数不变；部分承担只计实际个人金额。保存未转录原文不改变汇总。
5. 点击“昨天”检查前一新加坡自然日；重启后原账本和汇总保持一致。当前无通知排程、未完成提醒或候选批准入口。

- 本地提交说明：`Add Stage 18 deterministic daily and monthly financial summaries`。仅提交本阶段九个文件，实际哈希在最终报告给出，后续补齐引用；不改写历史、不推送。**下一未完成 Stage 19，下一已批准无；Stage 18 完成后停止。**

## Stage 17：财务专项验证与历史兼容（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅本阶段获批；用户明确同意三个内部批次连续完成和超过时间指南。完整阅读三份根文档后，核对 Stage 13–16 全部账户模型／管理、财务字段、金额解析、纯核算、保存／编辑／删除、保守迁移、启动门及界面接入，保留现有有效实现。初始工作区干净，Stage 16 提交 `d0f4178`。
- 本阶段不实现日期／分类汇总界面、AI、候选、批准发布、CSV 或通知；未新增持久字段、账户类型或 RMB 账户，不重建或清空数据。生产修改仅收紧两个已由测试复现的异常数据边界，没有财务架构重设计。

### 新增测试与核查结论

新增 **25 项确定性测试**，所有金额期望独立计算，使用 Int64 分；固定场景／日期与隔离存储，随机 UUID 只用于身份及临时目录隔离，不影响金额预期。

| 测试文件 | 新增项数 | 验证内容 |
| --- | --- | --- |
| `SimpleLedgerTests/FinancialIntegrityEngineTests.swift` | 13 | 普通收支、人民币／未指定、非个人收付、取现／充值、退款、部分承担和调整的完整混合场景；两层独立变更、最大值转账守恒、26 种账目顺序、625 个有界整数元组、216 次极值抵消排列验算、真正溢出／总收支溢出、整组失败、防重复身份／变动、非法引用／结构、精确金额往返及非法格式 |
| `SimpleLedgerTests/FinancialIntegrityLifecycleTests.swift` | 5 | 13 笔同日账目逐笔核算；每次重开后逆序逐笔删除各类影响；同日同内容独立记录和历史日期跨年／闰日修改；负初始余额更正、同名账户／改名稳定身份；双账户变化经人民币／未指定／重新分配后，实际金额保持且旧变动槽与旧账户引用清空 |
| `SimpleLedgerTests/FinancialIntegrityMigrationTests.swift` | 7 | 冻结 Stage 14 真旧 schema 升级后的金额核对、编辑／删除与重开；40 种持久状态组合；9 类损坏财务列；未知版本／状态隔离；异常编辑与部分新字段缺版本回归；真正旧 nil-actual 待复核记录保持原有明确账户修复路径 |

- 混合持久账本的 13 笔金标准：初始余额银行 100000、第二账户 20000、交通卡 3000 分；最终分别为 **152220、24800、4875 分**，个人收入 **52000**、支出 **3160**、净额 **48840 分**。每次保存和逆序删除均核对独立预期，账户余额变化合计不替代实际个人收支。
- 内部转账／充值 actual=0、两账户一减一增；非个人 SGD 收付／调整只影响对应账户，均不增加个人收入或消费。人民币及未指定支出正常进入支出而无 SGD 扣款；退款按现有正向实际收支规则，部分承担保留 actual 与账户额差异。
- 编辑／删除／重分配／支付切换后重新核算；重复保存／读取／启动不累加余额，重开后无陈旧变动。初始余额更正只替换初始值，不产生个人收入或调整交易；账户改名不改变 UUID 或已存变动。
- 核算只读已提交且有效的正式交易。异常已批准财务结构报错，不返回部分余额；未知版本／状态、未批准或未解决记录排除。候选模型尚未实施，本阶段不冒充 Stage 22–24/29 的真实候选隔离或批准流程验收。

### 已复现并修复的缺陷

1. **异常财务值被普通编辑重新解释。** 原 `canEditFinancials` 在读取新财务字段失败时，仅凭旧个人类型放行；未知批准状态也未先拒绝。仅修改备注可能将独立 actual=-850 分按旧 magnitude=580 分误重算为 actual=-580 分，或将未知记录重新批准。新增回归先实际失败：23 项新测试中 22 项通过、1 项失败（30 个断言问题）。现只允许已知版本／状态且结构有效的记录，或确实为空的旧个人财务值；未知／损坏的新值不能经列表入口或直接调用编辑服务回退解释。正常旧迁移 needsReview＋nil actual 的显式账户修复仍通过正对照测试。
2. **缺失版本被启动迁移误当旧数据。** 原迁移仅检查 `financialVersion == nil`，可能覆盖部分已存在的新 actual／支付／变动／状态／复核说明。第二组回归在编辑修复后运行，6 项中 5 项通过，新增迁移回归失败（75 个断言问题）。现仅在新增财务列全部为空时推断真正旧账；部分新字段保留逐列原值，重复启动零改写，继续显示待复核并排除核算。
3. **已有 UI 测试输入定位不稳定。** 首轮人民币切换 UI 在创建后续收入时未能把 12.50 填入金额框，仍读取到占位文字而失败。只修正 `FinancialUITests` 共用输入辅助方法：空字段直接输入，非空字段用原生全选替换，移除键盘滚动后可能失效的二次边缘坐标点击；金额／余额／重启断言均未放松。

### 实际验证与证据

- Xcode 27.2（27B52）、原 `SimpleLedger` scheme、Debug、iOS 27.2。本次修改前 iPhone 18 Pro 基线 **126 项单元／持久化全部通过**。最终 iPhone 18 Pro 模拟器应用 `BUILD SUCCEEDED`、测试 `TEST BUILD SUCCEEDED`。
- 最终单元／持久化在 iPhone 18 Pro Max 独立测试宿主运行：**151 项、21 组、0 失败，TEST EXECUTE SUCCEEDED**；包括原有 126 项与新 25 项，未把参数场景或重复执行累加为测试项。两处缺陷均先记录真实失败，再修复并通过完整回归。旧 Stage 07／11／12／14 schema、既有保存失败回滚／重试与来源保留测试一并通过。
- UI 首轮运行 5 项：核心财务 1 项通过／1 项输入定位失败，特殊财务 3 项均通过（独立金额／方式切换、非个人收付／调整／重启、双账户守恒／编辑删除／重启）。特殊财务 3 项在原生产二进制上运行；最后保护条件仅影响异常存量，正常特殊编辑另由最终单元验证。共用输入辅助方法修正后的核心财务 **2 项在最终二进制补跑全部通过，0 失败，TEST EXECUTE SUCCEEDED**。累计 5 项不同的财务 UI 最终均有本次通过结果，未把首轮整体失败写成通过，也未声称重跑全部历史 UI。
- 单元宿主显式设置 `-stage07-empty-ledger-test`，UI 各自用 UUID 磁盘目录，旧 schema 与异常列均仅在临时测试库构造。原库测试前为 11 笔交易、9 条 RawEntry、0 个账户、0 条 Item；最终只读逐行 SHA-256 核对四个实体全部行均与测试前完全一致。
- 临时证据前缀 `/tmp/SimpleLedger-Stage17-`：`test-build.log`、`baseline.log/.xcresult`、`regression-build.log`、`regression-before-fix.log/.xcresult`（编辑失败）、`migration-regression-build.log`、`migration-before-fix.log/.xcresult`（迁移失败）、`final-test-build.log`、`final-unit.log/.xcresult`、`final-build.log`、`financial-ui.log/.xcresult`（首轮 UI 有失败）、`final-financial-ui.log/.xcresult`（补跑）；以及 `data-before.json`、`data-after.json`。临时文件可能被系统清理。
- 复现方式：在现有项目运行全部 `SimpleLedgerTests`（包含三个 `FinancialIntegrity*Tests`），以及 `FinancialUITests`、`SpecialFinancialUITests`。命令行先 `xcodebuild ... build-for-testing`，将生成 `.xctestrun` 中单元目标 `CommandLineArguments` 设为 `[-stage07-empty-ledger-test]` 后运行 `test-without-building -parallel-testing-enabled NO -only-testing:SimpleLedgerTests`；界面测试沿用其显式 UUID 隔离参数，不用真实账本作测试样本。应用构建命令仍为 `xcodebuild -project SimpleLedger.xcodeproj -scheme SimpleLedger -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build`。

- 最终差异与独立审查通过，`git diff --check` 通过。构建工具移除的 `zh-Hans` 支持声明已原位恢复；主计划、项目配置、持久模型和余额引擎最终无差异，Stage 01–16 历史完成正文保留。

### 范围限制与手动验收

- 未发现需要重大架构重设计的缺陷。异常／未来格式记录保留并阻止普通编辑，尚无专门数据修复入口；不得将此描述为已自动修复损坏数据。已批准但结构损坏的记录会使核算安全报错，不能以部分数字冒充成功余额。
- 既有 UI-01 输入布局警告、Debug 原文删除 actor 隔离警告及 App Intents 元数据跳过警告仍见本次日志，未扩大范围修复。未做真机、真实磁盘耗尽／断电、大字体或飞行模式测试；保存失败沿用注入故障验证。实际候选／批准、日期及分类汇总、通知、导出均未实现。
- 手动验收：使用自己创建的两个测试账户（100.00／20.00），记录支出 10.00 且独立银行减少 20.00，应为 actual=-10、余额80／20；将个人支出改为15.00（actual=-15.00）仍为80／20，切人民币恢复100／20，再指定第二账户后为100／5。重启后相同，删除后恢复100／20。
- 再记银行取现50至第二账户，应为50／70且个人收支0；改为20后80／40，删除恢复100／20。非个人付12／收100和明确调整5，应只改变账户而 actual=0；更正初始余额和改名不新增交易。取消不写入，同日相同内容的两次明确新增应保留两笔；反复打开账户不重复扣款。测试结束只清理自己明确创建的数据，不重置数据库。

- 变更文件：两个生产文件 `SimpleLedger/Transactions/ManualTransactionSaver.swift`、`SimpleLedger/Finance/LegacyFinancialMigration.swift`；上述三个新增测试文件；`SimpleLedgerUITests/FinancialUITests.swift` 的输入辅助方法；`PROGRESS.md` 和 `AGENTS.md` 的进度交接。主计划、持久模型、余额引擎和项目配置保持不变。
- 本地提交说明：`Verify Stage 17 financial integrity and protect uncertain stored values`。最终检查与验收通过后仅提交本阶段八个相关文件，实际哈希在最终报告提供；不改写历史、不推送。Stage 17 已完成并停止；下一未完成 Stage 18，下一已批准无。

## Stage 16：特殊财务录入与双账户操作（已完成）

- 日期：2026-11-04（Asia/Singapore）。仅 Stage 16 获批，用户另行明确同意三个内部批次连续完成及超过时间指南；Stage 17 不在授权内。完整读取根三份文件后检查源码、测试、Git 与真实阶段边界，Stage 15 基线提交 `17d3bc5`，初始工作区干净。
- Stage 15 核验：保留 `FinancialEngine` 对 actual 与账户变动分别计算、整数防溢出、只读已提交正式账目及确定性余额重算；旧保守幂等迁移不改。首先实际运行财务引擎／集成／迁移 30 项基线并通过，不用历史通过替代本次检查。

### 本次实现

- 复用现有手动表单，类型显示“个人支出／个人收入／资金往来”；资金往来使用既有非个人收付、内部转账、余额调整用途，不新增生活场景子类型或持久字段。普通主金额与按需展开的“账户变化”保留简洁，资金往来显示实际个人收支 0、无个人分类。
- 人民币个人消费保持负 actual、零 SGD 账户变动及独立人民币支付标识；输入的是用户提供的 SGD 等值。非个人代付用账户负变化、收到 SGD 并给对方 RMB 用账户正变化，两者 actual=0，人民币信息仅作备注；不创建 RMB 账户或余额，不查询汇率或换算。
- 内部转账必须 actual=0、两个不同的真实 SGD 账户、非零且一正一负等额；预览／新增／编辑共享业务校验。普通个人交易可明确填写 0–2 条独立变动，不强制将所有双账户值都当转账。余额调整必须一条明确非零变动、actual=0，通过账户行左滑“调整余额”或手动资金往来入口记录，初始余额不变。
- `ManualMovementDraft` 是临时表单行，账户引用可在编辑时留空但正式保存前必须选择现有账户。所有变动 UUID 在独立保存上下文重新核验，拒绝缺失、重复、过多变动和不守恒；金额文本精确解析为 Int64 分，支持有符号账户变化与边界检测。
- 用户可独立修改个人实际金额、账户、方向和金额，部分承担例如 actual=-10、账户=-20 能保持一笔。切换 SGD／人民币／未指定明确移除或重新产生账户影响，隐藏的旧自定义值不会在返回 SGD 时悄然恢复。资金往来转为个人收支时需要重新填写个人金额，不把账户额猜作个人额。
- 账本支持有效特殊交易编辑／确认删除，并显示不计个人收支、账户名称及各自变化；取消不保存，失败回滚，按原 ID 更新，重复保存／编辑不累计余额。保留旧原文、来源快照、确认状态及未变化的旧字段投影；已有独立财务值默认带入编辑，旧未知或不符合明确业务规则的特殊记录不自动解释或批准。
- 差异审查补强三个边界：普通记录修改主金额再开启自定义时复制当前预览金额／方向；服务层收到未通过读取器构造的“保留现有账户”草稿，也保留已存在的独立变动，不能退回同额；旧有效人民币记录即使旧 magnitude 与 actual 不同，元数据编辑仍保留人民币支付标识。相应用例加入本次回归。

### 变更文件

- `Transactions/ManualMovementDraft.swift`：表单变动值及特殊业务校验；`ManualTransactionSaver.swift`、`TransactionEditor.swift`、`SGDAmount.swift`：独立金额录入、统一校验、编辑兼容及有符号解析。
- `Features/Transactions/ManualTransactionView.swift`：三类录入、用途、独立账户变动及金额方向；`Features/Accounts/AccountsView.swift`：明确余额调整入口；`Features/Ledger/LedgerView.swift`、`Transactions/LedgerPresentation.swift`：特殊交易编辑／删除及简洁两层显示。
- `SimpleLedgerTests/SpecialTransactionTests.swift`：新增本阶段业务和边界测试；`FinancialIntegrationTests.swift`：独立实际金额可编辑且不覆盖账户额；`LedgerTests.swift`：非个人收付显示名称。
- `SimpleLedgerUITests/SpecialFinancialUITests.swift`：三项隔离磁盘端到端测试；`PROGRESS.md`、`AGENTS.md`：实际进度与交接。主计划、财务持久模型、原核算引擎与迁移规则保持不变。

### 本次验证证据

- Xcode 27.2、原 SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2。Stage 15 基线测试构建及 30 项财务测试通过；Stage 16 应用构建与测试构建成功。单元宿主显式使用既有 `-stage07-empty-ledger-test` 内存隔离，UI 使用 UUID 独立磁盘目录；未卸载、重置或把真实库用于迁移测试。
- **累计 126 项不同的单元／持久化测试全部取得通过结果**：完整运行先后通过 123、125 项；最后增加人民币旧值兼容用例后，受影响的特殊业务 20 项与财务集成 14 项合计 34 项再次通过。覆盖五类必需场景、独立金额与双账户覆盖、切换方式、编辑／删除重算、重复保存／编辑、无效或缺失引用、转账守恒、失败回滚／重试、磁盘重开、来源与批准状态保留、整数边界和旧 schema 回归；不把重复运行累加为不同测试数。
- **8 项相关 UI 最终全部通过**：原有账户选择 1 项、核心财务 2 项、手动新增／编辑删除 2 项，以及新特殊业务 3 项。最初新 UI 因真实默认 0.00 的替换操作失败；随后修正 DisclosureGroup 父标识覆盖子控件标识；再根据控件层级／录像修正键盘滚动后的旧坐标、空白长按与部分删除，使用滚动定位后的原生全选替换。保留所有失败轮次，未放松金额／余额断言。最后独立金额与支付互切／重启单项通过（127.882 秒），非个人及转账两项通过（111.088／158.378 秒）。
- 截图复核发现账户页新增的左滑说明未显示，改用明确的纵向布局承载说明／核算提示；最终应用和测试重新构建成功，非个人收付／余额调整／重启再次通过（110.373 秒），并明确断言调整说明实际可见。最后仅改说明布局及对应验证，未重复运行不受影响的单元或其他 UI。未把本次相关 8 项表述为重跑全部历史 UI。
- 真实库只读逐行 SHA-256 与测试前一致：**11 笔交易、9 条 RawEntry、0 个账户、0 条 Item**；摘要 `/tmp/SimpleLedger-Stage16-data-before.json`、`/tmp/SimpleLedger-Stage16-data-after.json`。本次 schema、Stage 15 核算引擎及迁移无差异，原始记录和来源关系保留。
- 日志位于 `/tmp/SimpleLedger-Stage16-` 前缀：`baseline-test-build-authorized.log`、`baseline-tests.log` 及 `.xcresult`；`test-build.log`、`tests.log` 及 `.xcresult`；`final-build.log`、`final-tests.log` 及 `.xcresult`；`verification-build.log`、`verification-tests.log` 及 `.xcresult`；UI 修正轮次为 `ui-recheck`、`ui-focus`、`ui-selection` 各自的 `-build.log`／`-tests.log`／`-tests.xcresult`；最后通过结果另含 `ui-special-final-tests.log` 及 `.xcresult`、`account-help-build.log`、`account-help-tests.log` 及 `.xcresult`。临时证据可能被系统清理。
- 最终差异检查与独立财务复核通过；没有新增货币浮点运算、RMB 账户、换汇、网络请求或后续阶段功能。恢复有效 `zh-Hans` 声明，主计划、项目配置、持久模型、旧核算与迁移文件最终无差异；Stage 01–15 历史正文逐字保留。`git diff --check` 通过。
- 初次受限环境无法连接 CoreSimulator，取得模拟器服务访问权限后正常编译；不是项目编译错误。已知历史 UI-01、Debug 原文删除 actor 隔离、App Intents 元数据跳过警告按实际日志记录，不扩大阶段修复历史问题。
- 本次未做真机、大字体、真实磁盘耗尽／断电验收；错误回滚使用注入失败。旧未知特殊记录仍保守待复核，本阶段不增加自动推断或专门历史修复流程。Stage 17 全面财务专项、18–19 统计界面及后续 AI／候选／CSV／通知均未实施。

### 手动验收

1. 用两个测试 SGD 账户（初始 100.00、20.00），人民币支付个人支出 8.00，应显示 actual=-8.00、两账户余额不变；切换第一账户后变 92.00，再切回人民币恢复 100.00。
2. 资金往来→非个人收付，第一账户减少 12.00 后余额 88.00；再记录收到 SGD 100.00 并给对方人民币，账户增加至 188.00。两笔实际个人收支都为 0，无正餐等个人分类。
3. 内部转账从第一账户减少 50.00、第二账户增加 50.00，合计余额不变；改成 49.00 或相同账户须拒绝保存。将原转账两边改为 20.00 后检查替换原影响，删除后恢复两账户原余额。
4. 账户行左滑“调整余额”，输入明确增减差额并保存，应新增 actual=0 的余额调整记录，初始余额不变；编辑／删除该笔后余额正确重算。
5. 个人支出填 10.00、选账户后展开并开启“单独填写账户变化”，改为减少 20.00；保存后 actual=-10、账户=-20。修改 actual 为 15，账户仍减少 20；切人民币后账户变动清除，再选 SGD 默认减少 15。
6. 取消修改不改变记录，重复点保存不重复记账，重启后结果保留。缺失／空账户、非法精度及超范围金额须拒绝保存。确认原账本、原文、账户仍在；仅清理自己明确创建的测试记录，不重置数据库。

- 本地提交说明：`Add Stage 16 special financial entries and independent account movements`。仅提交本阶段相关文件，实际哈希在最终报告给出，后续补齐引用，不为自引哈希改写历史，不推送。Stage 16 已完成并停止；下一未完成 Stage 17、下一已批准“无”。

## Stage 15：核心财务核算（本次获批范围已完成）

- 日期：2026-11-04（Asia/Singapore）。先完整阅读三份文件，核对 Stage 14 源码、模型、手动编辑、持久化、迁移测试和历史日志；初始工作区干净，前阶段提交 `4136311eb810b9174366c9805376f680115f0f8f`。用户先要求完成只读审查，再明确批准完整 Stage 15，允许超过时间指南；迁移与不变量、实现、验证三个内部批次均属于本阶段，不授权 Stage 16。

### 开发前迁移风险与财务不变量

- 旧 `amountCents` 是正数幅度（调整例外），不能原位改成新有符号金额，也不能把来源／目标 UUID 无条件当作真实 SGD 账户。新字段使用可空原生属性增量加入，保留旧字段、实体名称、稳定 ID、原输入、来源快照及创建／修改时间；`nil actual` 是未知，不以 0 填补不明经济含义。RawEntry、SGDAccount 的持久字段和原存储位置保持不变，没有对象关系／级联删除、账户合成、数据库替换或清空。
- 每笔财务值有独立 actual、0～2 条不同账户的有符号变动以及可选支付方式。个人支出取 actual 负值的绝对值，收入取正值，净额取有符号合计；0 不构成个人收支。账户余额只取初始余额与确认有效正式交易的对应变动，绝不以变动合计推导 actual。
- 普通交易明确选择真实账户时默认同额；未指定账户或人民币消费没有 SGD 变动，人民币支付也不是账户。实际账户引用、变动数量／重复账户、方式一致性和结构完整性均需本地校验。
- 核算读取已提交快照，排除其他上下文未保存草稿、未确认及待复核记录。新独立财务有效状态与版本是入账边界；旧 AI `succeeded`、RawEntry 状态或来源关系均不单独构成批准。未完成迁移和重要歧义不计入，界面明确提示排除笔数／复核状态。
- 所有金额、变动与计算均使用 Int64 分，不用 Float／Double。求和先抵消异号，避免 `Int64.max + 1 - 1` 等可表示最终结果因顺序而误溢出；无法表示的总额／支出绝对值安全报错，拒绝重复标识和错误结构，不返回绕回、截断或部分成功余额。
- 每次余额从初始值和当前有效账目重新推导，不持久化增量余额。编辑、改账户、切支付方式和删除只改变对应交易内容，下一次读取重新计算；重复读取、重复保存防护和程序重开不能再次扣减。

### 本次已实现行为

- `LedgerTransaction` 新增可空 actual、两个独立账户／分值槽位、支付方式原值、财务状态原值、版本和复核原因。`setFinancials/readFinancials` 统一检查结构；旧财务字段保留供兼容与核对。通用模型允许 actual=0、实际与账户金额不同、正负变动及两账户值；不据此开放 Stage 16 的特殊业务录入。
- `FinancialEngine` 是不依赖 SwiftUI／SwiftData 的纯值校验与计算引擎，输出各账户余额及个人收入／支出／净额；`FinancialLedgerReader` 仅查询已提交正式记录，既不触发迁移也不写入账户。读取错误／溢出不展示旧缓存余额为成功结果。
- `LegacyFinancialMigration` 只处理 `financialVersion == nil` 的记录：仅旧 `.notRequested` 且复核为 `.notRequired/.approved`、金额为正、分类及账户方向符合既有普通手动收支契约时映射。没有账户的明确个人收支正常迁移；明确账户须实际存在。旧特殊类型全部保守复核，未知／双向／异常方向引用、非法金额／分类、AI 状态及未完成复核均保留原字段并标需复核，不猜测资金影响。
- 迁移使用独立上下文，整批一次保存，失败全部回滚并可重试。每条版本标记使已成功／已复核记录都不被重复推断；后来新增了同 UUID 账户也不会自动批准旧复核记录。启动门在回填成功前不显示财务页面；失败显示中文重试入口，不删除或替换存储。
- 普通手动新增以用户保存为明确确认；现有共用表单选择真实账户／人民币支付／未指定，按需展开只读账户变化预览。支出／收入方向、金额、账户重分配及方式切换一并保存新旧兼容字段；人民币用于个人消费，缺 SGD 等值不能保存。独立支付方式为空的合法同额账户记录可编辑且默认保留空值，只有显式选择才补方式。
- 取消和失败不改变持久财务值；失败重试不重复新增／扣款。旧 AI、旧复核状态未通过或已有待复核财务值的记录，普通编辑仍保持排除，不被当作批准。旧手动记录的引用歧义默认保留，用户明确重新选择并保存有效普通收支后可按手动保存确认；已有实际／账户不同的独立金额记录限制为安全元数据编辑，不能被普通表单默认同额覆盖。
- 账本优先显示实际个人金额、支付方式和“待复核／未计入核算”；旧无法迁移记录保留原金额可核对。账户列表显示初始余额及重新计算的当前余额，存在未计入记录或核算错误时提示原因。未增加日期／类别汇总页面、AI、候选、批准发布、导出或通知。

### 本阶段变更文件

- `SimpleLedger/Finance/FinancialEngine.swift`、`FinancialLedgerReader.swift`：独立财务值、校验、精确求和及只读核算。
- `SimpleLedger/Finance/LegacyFinancialMigration.swift`、`FinancialStartupView.swift`、`SimpleLedger/SimpleLedgerApp.swift`：保守幂等回填、失败重试门及 Debug 测试隔离。
- `SimpleLedger/Models/LedgerTransaction.swift`：仅增加可空财务属性及其校验访问方法；`Models/SGDAccount.swift` 仅同步初始余额语义注释，持久字段不变。
- `SimpleLedger/Transactions/ManualTransactionSaver.swift`、`TransactionEditor.swift`、`Features/Transactions/ManualTransactionView.swift`：普通交易双层保存、支付方式、编辑／失败边界及预览；`Transactions/LedgerPresentation.swift`、`Features/Ledger/LedgerView.swift`：实际金额与复核／方式显示；`Features/Accounts/AccountsView.swift`：重新计算的账户余额；`Features/Accounts/AccountEditorView.swift`：初始余额说明同步为更正后重算当前余额。
- `SimpleLedgerTests/FinancialEngineTests.swift`、`FinancialIntegrationTests.swift`、`FinancialMigrationTests.swift`：分别新增 12、14、4 项核心／集成／迁移测试，共 30 项。
- `SimpleLedgerTests/Stage14StoredModels.swift`：冻结含来源字段的旧模型；`RawEntryRelationshipMigrationTests.swift`、`RawEntryTests.swift`、`SGDAccountMigrationTests.swift`：复用真正 Stage 07／11 冻结字段、修正 Stage 12 旧 fixture，保持升级后原有字段断言。
- `SimpleLedgerUITests/FinancialUITests.swift`：2 项财务界面回归；`SimpleLedgerUITests/SimpleLedgerUITests.swift`：旧磁盘 UI 测试统一使用独立 UUID 目录并保留重启场景。`PROGRESS.md`、`AGENTS.md`：授权、实际范围、证据及交接；主计划未改写，Xcode 项目配置无最终差异。

### 本次验证证据

- Xcode 27.2、原 SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2。初次与最终应用构建均为 `BUILD SUCCEEDED`；审查修正及最终文案／隔离断言后的测试构建均为 `TEST BUILD SUCCEEDED`。测试运行使用 `/tmp/SimpleLedger-Stage15-DerivedData/Build/Products/Stage15-Isolated.xctestrun`，单元宿主显式附加既有 `-stage07-empty-ledger-test` 内存参数，另有 Debug XCTest 环境／类检测。
- **106 项单元／持久化（17 个测试组）及 17 项 UI 全部通过，0 失败，整套 `TEST EXECUTE SUCCEEDED`**。单元结果见 `/tmp/SimpleLedger-Stage15-tests.log` 第 265 行，含既有 76 项及新增 30 项。UI 为账户 4 项、新财务 2 项及既有 11 项，完整执行约 13 分 32 秒，验证改金额、账户重分配、反复查看、删除、人民币／未指定互切及重启，兼顾原文保存／历史／删除与导航回归。
- 核心测试覆盖普通支出／收入、未指定／人民币、actual=0、独立正负及双账户变动、actual 与变动不等、未批准／待复核排除、重复账户／交易 ID、缺失账户、方式冲突、Int64 边界／支出绝对值溢出、异号抵消及顺序独立、重复计算不改初始值。
- 集成测试覆盖手动保存／改金额／收支切换、改账户／清空、人民币互切、可选支付方式保留、失败保存／更新／删除及重试、反复只读不提交其他草稿、复核／AI 状态不被普通编辑批准、独立金额元数据编辑安全、磁盘重开／改名／删除重算，以及两条变动与精确大整数持久化。
- 冻结 Stage 14 临时磁盘库含 24 种旧交易，升级后逐字段核对身份、日期、金额、账户引用、元数据、AI／复核／结清状态、来源快照及 RawEntry／Item／账户。验证两次重开、第二次迁移零写入、整批故障回滚／重试、外部草稿隔离、新财务值不覆盖、需复核记录不自动重迁、空库不造数据；真正 Stage 07／11／12 旧 schema 回归亦通过。
- 每个磁盘 UI 使用显式 UUID 独立目录，进程重启复用本测试文件，内存样本继续隔离。未卸载、清空或用用户数据库运行迁移 fixture。整套测试后仅同步账户初始余额说明、补强“容器创建前已识别测试宿主”的 Debug 证据及断言、完善注释；重新构建后，受影响 `FinancialIntegrationTests` **14 项全部通过**。首次按方法筛选未匹配 Swift Testing、实际 0 项，未当作验收；随后按测试组补跑取得真实结果。最后文案已编译，未重复运行无行为变化的 UI。
- 测试前后重新定位真实库，以 SQLite 只读查询比较原业务列及主键的逐行 SHA-256（排除内部实体编号／版本列，不输出内容）。原有 **11 笔交易、9 条 RawEntry、0 个 SGDAccount、0 条 Item 全部一致，旧表结构也未改变**；摘要 `/tmp/SimpleLedger-Stage15-data-before.json`、`/tmp/SimpleLedger-Stage15-data-after.json`。真实库没有被测试打开升级；实际升级路径的依据是独立冻结旧 schema 测试，不冒充所有设备实测。
- 日志：`/tmp/SimpleLedger-Stage15-build.log`、`/tmp/SimpleLedger-Stage15-test-build.log`、`/tmp/SimpleLedger-Stage15-final-test-build.log`、`/tmp/SimpleLedger-Stage15-tests.log` 及 `.xcresult`、`/tmp/SimpleLedger-Stage15-verification-build.log`、`/tmp/SimpleLedger-Stage15-host-isolation.log` 及 `.xcresult`（筛选 0 项）、`/tmp/SimpleLedger-Stage15-host-isolation-recheck.log` 及 `.xcresult`（14 项通过）、`/tmp/SimpleLedger-Stage15-final-build.log`。临时证据可能被系统清理。
- 最终差异审查：只有交易新增 9 个可空持久字段，旧字段和 RawEntry／SGDAccount／Item 持久结构不变；检查金额计算不使用 Float／Double、来源关系及旧数据语义保留、无数据库重建／余额增量写入。独立复核未发现新增问题；`git diff --check` 通过。构建工具移除的 `zh-Hans` 声明原位恢复，项目配置与主计划最终无差异；Stage 01–14 历史完成记录逐字保留。

### 已知限制与手动验收方法

- 通用值结构不等于 Stage 16 非个人业务录入、内部转账守恒业务校验或明确余额调整入口；旧特殊类型继续保留并待复核，未实现专门修复界面。部分承担／双变动值的保存与计算已测，普通表单不会擅自覆盖其金额。Stage 17 全业务专项验收、Stage 18–19 日期／类别统计及 Stage 22–24 真实候选／批准隔离仍待单独授权。
- 既有 UI-01（输入布局非有限尺寸）、Debug `persistDeletion` actor 隔离和 App Intents 元数据跳过警告仍出现，未扩大范围修复或声称解决。未做真机、大字体、实际断网、真实磁盘耗尽／断电验收；保存失败通过注入模拟。独立临时旧 schema 升级通过不等于所有真实设备迁移已验收。

1. 保留应用与数据库，在现有项目运行 iPhone 应用；第一次进入等待本机账目检查。确认旧账本、原文和来源仍在，不需要重新录入或重复确认原有明确手动交易。
2. 创建两个测试 SGD 账户，初始余额分别 100.00 和 20.00；保存第一账户支出 5.80，核对账户余额 94.20／20.00。将同笔金额改为 8.50，再重分配第二账户，分别应为 91.50／20.00、100.00／11.50；反复进出页面不变。
3. 将同笔切为人民币支付或未指定：个人金额仍为 -8.50，两个 SGD 余额恢复 100.00／20.00；再次指定账户只产生一条同额变动。使用说明中的 SGD 等值，不输入人民币金额进行换算。
4. 保存收入并检查对应账户增加；修改收支方向、改账户名称、确认删除交易后核对即时重算。取消编辑／取消删除应完全保留原值；终止进程后重新打开确认持久结果。
5. 查看“账户变化”展开区与账本标记；遇到旧未知账户或特殊记录，应看到待复核／未计入提示及原信息，不能以新建同名账户或反复重启绕过复核。核算超范围时应提示错误而非显示错误数字。
6. 回归首页保存原文、历史两类与原文删除安全，确认保存／查看原文不改变余额；运行上述单元测试组及财务 UI 测试。验收结束后只删除明确创建的测试数据，不清空数据库。

- 本地提交说明：`Add Stage 15 core financial accounting and safe legacy migration`；实际哈希在最终报告提供，后续再补入引用表，不为写入自身哈希改写历史，不推送。Stage 15 已完成并停止，下一未完成 Stage 16、下一已批准“无”。

## Stage 14：账户管理界面（本次获批范围已完成）

- 开发／首轮验证日期：2026-11-03；最终收尾日期：2026-11-04（Asia/Singapore）。用户明确授权仅 Stage 14，两次“继续”均是完成本阶段。完整阅读三份文档并核对 Stage 13 提交 `b8a67ee914458671192d2232582ba7f9c182bc0f`、账户实体、容器、旧表单与测试；原工作区干净。历史日志证实 Stage 13 构建及 63 项单元／持久化通过。主计划的较早状态作为修订时快照保留，不改写需求。
- 账户入口由占位页替换为原生 SwiftUI 列表及共用新增／编辑表单，展示用户真实配置的 SGD 账户、类型和初始余额；支持多个银行账户及四种既有类型。名称必填，类型可改，别名可逐项增删；所有金额只使用精确整数分，初始余额接受零、负数、至多两位小数及 Int64 边界，非法值／溢出不保存。
- 账户编辑采用值草稿，取消／关闭不修改数据库；保存复用原容器的独立上下文，显式保存、失败回滚、保留输入并允许重试，单表单防连点重复。更新按原 UUID 查找，改名／类型／别名／初始余额均不换 ID，不修改旧交易或 RawEntry；不存在的账户不会被重建。未增加账户删除入口或级联关系。
- 初始余额明确标注为起始金额，账户页提示“当前余额尚未计算”；更正既有初始余额须确认旧值与新值，取消确认继续编辑，确认才整体保存。更正不是当前余额调整，不创建交易。负余额开关支持十进制键盘输入，兼容粘贴正负号／首尾空白；别名删除使用受保护的值绑定。
- 复用手动收支表单选择任一真实 SGD 账户或未指定；新增默认未指定，即使只有一个银行账户也不自动分配。保存前重新核对选中 UUID 是否存在；支出写来源、收入写目标，不改初始余额、不计算账户影响。普通编辑默认保留未知／双账户／异常方向旧引用；明确改选或清空才替换。用户切换收支类型时，仅已知且方向明确的常规单账户保持选中并更新对应引用方向；未知或复杂旧引用保留原样。
- 范围：本次按用户具体账户界面授权完成；交易仍为旧 `amountCents/type/sourceAccountID/destinationAccountID`，未加入 `paymentMethod/actualAmountCents` 或独立变动，人民币支付界面与两层金额编辑须随相应字段在后续获批范围落地。人民币／未指定均不是账户，币种固定 SGD，无 RMB 账户。未实施余额引擎、汇总、AI、候选、导出、通知或 Stage 15 功能。

### 本阶段变更文件

- `SimpleLedger/Accounts/AccountStore.swift`：账户草稿／快照、校验、稳定排序、独立保存与回滚。
- `SimpleLedger/Features/Accounts/AccountsView.swift`、`AccountEditorView.swift`：列表、增改、别名及初始余额确认。
- `SimpleLedger/ContentView.swift`、`Features/Home/HomeView.swift`：账户路由及预览 schema 补齐。
- `SimpleLedger/Transactions/ManualTransactionSaver.swift`、`TransactionEditor.swift`、`Features/Transactions/ManualTransactionView.swift`：可选账户、显式重分配、验证及旧引用保留。
- `SimpleLedger/Accounts/Stage14UITestSupport.swift`、`SimpleLedgerApp.swift`：仅 Debug、必须同时提供测试参数及有效 UUID 才使用独立磁盘测试库；重启复用同一测试文件，不播种、不删除生产数据，默认生产配置／位置／schema 不变。
- `SimpleLedgerTests/AccountManagementTests.swift`、`TransactionAccountTests.swift`：新增 7 项账户和 6 项交易账户测试。
- `SimpleLedgerUITests/AccountManagementUITests.swift`：新增 4 项界面测试；原 `SimpleLedgerUITests.swift` 仅更新账户导航断言。
- `PROGRESS.md`、`AGENTS.md`：实际范围、证据和交接；主计划不变。

### 本次验证与限制

- Xcode 27.2、SimpleLedger scheme、Debug、iPhone 18 Pro／iOS 27.2：应用 `BUILD SUCCEEDED`。初次模拟器枚举受到环境访问限制，获准后正常构建与测试，无卸载或清空设备。
- 首轮 `TEST SUCCEEDED`：75 项单元／持久化与 5 项 UI 全部通过。覆盖正常／非法金额、Int64 正负边界、多银行账户、稳定 ID、取消编辑、保存失败回滚重试、缺失账户拒绝重建、旧引用／原文保留及临时磁盘多次重开；UI 覆盖非法输入／取消新增、多账户／改名／类型／别名／初始余额确认／重启、交易第二个账户／取消改选／清空／重启，并回归原导航与手动校验。
- 审查后补强负余额符号、别名移除绑定及常规已知账户的收支方向，补充第 6 项交易账户测试和第 4 项 UI；第二轮 13 项受影响单元／持久化测试及 3 项 UI 通过（包括收支切换、旧编辑／删除），新负余额／别名删除 UI 在点击开关处失败。改为点击实际开关后负号断言通过，但空别名输入时通用替换 helper 的额外点击丢失焦点；仅调整这项测试的空字段输入方式后，2026-11-04 单独补跑通过（45.945 秒，`TEST SUCCEEDED`），确认负余额、首／末别名移除及进程重启。累计 **76 项不同的单元／持久化测试及 7 项不同的 UI 测试最终全部通过**。两个失败轮次均保留，没有记为通过；没有重复运行不受最后改动影响的测试。
- 账户 UI 使用 UUID 独立测试磁盘库；持久化测试使用内存／自己的临时目录。测试前真实库为 9 条 RawEntry、11 笔 LedgerTransaction、0 条 Item、0 个 SGDAccount；测试后重新定位应用目录，只读逐行 SHA-256 比对四个实体，原有数据完全一致，正式库仍为上述条数。旧编辑／删除 UI 只删除其本轮明确创建的记录；没有清空或替换数据库。
- 保留历史 UI-01 输入布局警告、Debug `persistDeletion` actor 隔离警告及 App Intents 元数据跳过警告；没有扩展范围宣称修复。未做真机、大字体／横屏、实际断网、真实磁盘耗尽／断电验收；存储失败通过注入测试。初始余额与引用持久化不等于新版余额计算已验证。
- 日志：`/tmp/SimpleLedger-Stage14-build.log`、`/tmp/SimpleLedger-Stage14-tests.log` 及 `.xcresult`、`/tmp/SimpleLedger-Stage14-final-tests.log` 及 `.xcresult`、`/tmp/SimpleLedger-Stage14-negative-ui-retry.log` 及 `.xcresult`（两轮含失败）、`/tmp/SimpleLedger-Stage14-alias-ui-final.log` 及 `.xcresult`（最后补跑通过）；真实数据摘要 `/tmp/SimpleLedger-Stage14-data-before.json`、`/tmp/SimpleLedger-Stage14-data-after.json`。临时证据可能被清理。
- 本地提交说明：`Add Stage 14 native SGD account management and account selection`；验收及 `git diff --check` 通过，在最终报告给出实际哈希，不为自引用改写历史，不推送。构建工具移除的 `zh-Hans` 声明原位恢复，Xcode 项目配置与主计划无最终差异。

### 手动验收 Stage 14

1. 在现有项目启动 iPhone 应用，保留原应用／数据库；首页进入“账户”，无账户时为空态。添加两个不同银行账户，填写名称／别名／初始余额，确认列表同时保留两者且金额标为初始余额。
2. 进入账户改名、改类型／别名，先取消并检查旧值，再保存；重启应用确认新值仍在。编辑相关交易应显示改名后的同一账户，旧交易数量和金额不变。
3. 将初始余额更正为 `80.50`，点保存后先选“继续编辑”；退出不保存应保留旧值。重新更正并确认后保存，重启确认保留。检查页面明确说明当前余额尚未计算。
4. 输入 `0`、`5.8`、负余额，分别确认规范两位小数；添加两个别名并移除首项／末项。尝试空名称、`1.001`、字母及超范围金额，确认中文错误且草稿保留，取消后没有额外账户。
5. 手动新增支出分别选择第二个银行账户及未指定，保存／重开编辑确认；改选后取消应保留原关联，明确清空后重启仍未指定。常规已知账户切换收入／支出后检查关联方向，金额保持。
6. 回归原首页保存原文、历史两类列表、账本手动编辑／确认删除、四入口往返保留输入；账户和原文互不删除。更多测试可在 Xcode 运行本节列出的测试类。
7. 本阶段已完成并停止，下一未完成 Stage 15，下一已批准阶段“无”；不能自动开始核算或其他后续功能。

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
- 账本行保持金额／类型／分类的简洁显示；Stage 15 已接入实际金额、支付方式和待复核提示，交易编辑页可查看真实账户名称并选择账户。无法解析的旧账户引用显示不可用并保留，不伪造账户信息；最终财务 UI 回归结果见本阶段记录。
- 构建产生 App Intents 元数据提取跳过警告，原因是项目未依赖 `AppIntents.framework`；本应用当前没有相关功能，构建成功。
- 当前最低 iOS 版本仍为项目原有的 27.2；部署兼容性与真机说明留待 Version 4.0 的 Stage 29 获批后检查（旧计划为 Stage 28）。
- 当前 `Item` 仍作为模板模型保留；Stage 04 的正式交易模型用于手动保存／编辑／删除，Stage 08–09 的 RawEntry 用于首页原文保存。只有成功点击“保存记录”的原文才持久化，未提交草稿仍仅在内存。Stage 10 历史、Stage 11 原文多选删除、Stage 12 关联维护及 Stage 13 账户模型已完成；Stage 14 本次账户界面范围已完成，验证见本阶段记录。
- 手动收支保存、Stage 06 编辑／删除、Stage 07 分组账本以及 Stage 08–11 RawEntry 已完成相应历史验证。Stage 15 两层字段、账户计算及普通收支迁移已完成本次构建／单元／持久化／UI 验证；Stage 18 日／月分类汇总和昨日已批准数值、Stage 19 年度／含端点自定义范围已完成，见各阶段记录；Stage 20 API 配置／Keychain／连接测试已完成（真实线上 API 未测）；Stage 22 三分区／主动转录／候选持久化及 Stage 23 编辑／全量明确批准已完成；Stage 24 中断恢复、防重及昨日综合未完成查询已完成；任意损坏数据自动修复未提供，CSV、正式账本批量管理及每日通知仍未实现／未验证。XLSX 要求已废止，不是待开发功能。
- Stage 08 的两项首页／导航 UI 回归再次出现 UI-01，见 `/tmp/SimpleLedger-Stage08-tests.log` 第 291、387 行；测试通过，未修改或宣称修复历史布局问题。Stage 08 当时未提供 RawEntry UI，Stage 09 加入首页保存；Stage 10 已完成历史查看，Stage 12 已补关联维护；Stage 22 后续已接主动转录，Stage 23 已接候选编辑和批准。
- Stage 09 的 UI 测试仍出现 UI-01，全部通过；实际断网、真机、真实磁盘故障及账户余额验证的限制见 Stage 09 记录。
- Stage 10 所选 15 项单元／持久化及 4 项 UI 最终通过；中断后的补跑及仍保留的 UI-01、长文本视觉／大字体／真机未测范围见本阶段完成记录。

## 手动验收现有界面

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 确认首页为“简记”，输入区显示“例如：今天中午吃蛋包饭花了5块8”。
3. 输入一句话，点击“完成”收起键盘，再点击“保存记录”；确认原文已保存但尚未入账，输入清空。空白输入不能保存。
4. 进入“历史记录”查看原文与新加坡创建时间，默认未转录，切换三分区后重开应用确认保留；主动转录后的候选可编辑／增删，明确整组批准前均未入账。“账本”仍是正式分组交易，账户页可管理 SGD 账户，设置可配置 API Key／模型并手动测试连接。四个入口往返均保留首页未提交草稿，未保存的密钥草稿离开设置即清空。
5. 可在 Xcode 测试导航器运行 `SimpleLedgerUITests`；历史保存/切换/重启和隔离空态、原空白拒绝/导航/手动记账/编辑删除及 Stage 11 原文批量删除测试均保留。各阶段实际运行范围见对应记录，Stage 12 运行了两项原文删除 UI 回归；Stage 13 无界面改动，当次未运行 UI；Stage 14 新增账户 UI 验证见本阶段记录。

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

- 2026-11-04：完成仅 Stage 14 账户界面收尾：新增／改名／类型／别名／初始余额确认，复用旧收支表单选择／清空真实账户，稳定 ID 和旧引用保留。构建成功，累计 76 项单元／持久化与 7 项 UI 最终通过；新增负余额／别名测试两次定位失败后单独通过，历史失败记录保留。真实 9 条原文／11 笔交易及空账户表摘要不变。补齐 Stage 13 提交 `b8a67ee`，同步 AGENTS；下一未完成 Stage 15，下一已批准无。提交说明 `Add Stage 14 native SGD account management and account selection`，完成后停止。

- 2026-11-04：按先审查后明确批准的仅 Stage 15 授权，完成两层财务存储、保守幂等迁移、独立整数核算、普通手动收支与余额界面接入。最终构建成功；106 项单元／持久化与 17 项 UI 全通过，最后启动隔离断言所在组 14 项补跑通过（首次方法筛选 0 项未计作通过）。冻结 Stage 07／11／12／14 旧库兼容测试、迁移失败回滚与重开通过，真实库 11 笔交易／9 条原文及空账户表的结构与摘要不变。补齐 Stage 14 提交 `4136311`，同步 AGENTS，保留历史及既有警告。提交说明 `Add Stage 15 core financial accounting and safe legacy migration`；下一未完成 Stage 16，下一已批准无，完成后停止。

- 2026-11-04：仅 Stage 17 获批并完成，用户同意三个内部批次连续执行。核查 Stage 13–16 后新增 25 项确定性财务测试，先复现再修复异常记录被普通编辑重新解释／批准及部分新财务列缺版本被误迁移两处边界；不改 schema 或余额引擎。最终构建及 151 项单元／持久化通过，5 项不同财务 UI 最终通过（保留一次输入定位失败及最终核心 2 项补跑），原有 11 笔交易／9 条原文和空账户／Item 表摘要完全一致。补齐 Stage 16 提交 `d0f4178`，同步 AGENTS 现状。提交说明 `Verify Stage 17 financial integrity and protect uncertain stored values`；下一未完成 Stage 18、下一已批准无，停止。

- 2026-11-04：仅 Stage 18 获批并完成，用户同意三个内部批次连续执行。先核实 Stage 17 提交、历史通过记录及两处财务修复，未发现严重未解决缺陷；新增固定新加坡日／月／前一日计算、一级分类／支出笔数及极简汇总页。最终构建、167 项单元／持久化和 2 项汇总 UI 全通过，原有数据逐行摘要不变；补齐 Stage 17 提交 `3cba29e`，同步 AGENTS，保留主计划及历史。提交说明 `Add Stage 18 deterministic daily and monthly financial summaries`；下一未完成 Stage 19，下一已批准无，停止。

- 2026-11-04：仅 Stage 19 获批，用户同意三个内部批次连续完成。核实 Stage 18 提交与历史验证后扩展固定新加坡整年／含首尾自定义日期、收入／个人总笔数及共用半开边界，账户核算和持久模型不变。构建与 178 项单元／持久化通过；首轮 3 项 UI 通过后截图发现滚动切换断言不足，补强真实选中状态并重跑 3 项全部通过，最终截图核对通过。原 11 笔交易／9 条原文和空账户／Item 摘要不变，补齐 Stage 18 提交 `a96e3f3`。同步 AGENTS，保留主计划和历史；提交说明 `Add Stage 19 yearly and inclusive custom-date summaries`。下一未完成 Stage 20，下一已批准无，停止。

- 2026-11-04：仅 Stage 20 获批，用户同意三个内部批次连续完成。核实 Stage 19 提交 `61c66f9` 与历史通过证据后，完成 Keychain、白名单模型选择、原生设置及仅模型元数据的连接测试。修正首次新增编译错误及两项 UI 定位后，应用／测试构建、207 项单元／持久化及 4 项相关 UI 最终通过；源码／应用日志秘密检查及真实数据摘要核对通过。没有真实 API 密钥／线上验证，不实施转录或后续阶段。同步 AGENTS，保留主计划与历史；提交说明 `Add Stage 20 secure OpenAI settings and connection testing`。下一未完成 Stage 21，下一已批准无，停止。

- 2026-11-04：仅 Stage 21 获批并完成，用户同意三个内部批次连续执行。新增独立语义解析契约、严格 schema／财务校验及 Responses 服务；41 项新测试后，最终构建、248 项单元／持久化和 1 项原文保存 UI 全通过，原库逐行摘要不变。中文例为模拟响应，未调用真实 API 或证明线上语义准确率；未接生产转录、候选持久化或批准。补齐 Stage 20 提交 `e74829e`，同步 AGENTS；提交说明 `Add Stage 21 semantic transaction parsing and strict candidate validation`。下一未完成 Stage 22，下一已批准无，停止。

- 2026-11-04：仅 Stage 22 获批，用户同意三个内部批次连续完成。核实 Stage 21 提交 `4a2e087` 后新增主动单条／批量转录、两个独立候选实体、来源快照／令牌、防重及中断本地恢复、三分区和删除保护。最终构建、265 项单元／持久化及 7 项相关 UI 全部通过，保留首次编译及旧 UI 断言失败／补跑记录；真实原库摘要不变，真实 API／真机未测。同步 AGENTS、保留主计划和历史；提交说明 `Add Stage 22 user-initiated transcription and persistent pending candidates`。下一未完成 Stage 23，下一已批准无，停止。

- 2026-11-04：仅 Stage 23 获批，用户同意三个内部批次连续完成。核实 Stage 22 提交 `f474079` 后完成逐笔候选编辑／增删／消歧、版本检查、单次保存的整组批准／来源／持久凭据及无需入账结束。最终应用／测试构建、291 项单元／持久化与 8 项相关 UI 全部取得通过结果，保留测试编译及首轮 3 项 UI 定位失败／补跑；冻结 Stage 22 旧库升级与原数据摘要不变核对通过。同步 AGENTS，保留主计划和历史；提交说明 `Add Stage 23 candidate review editing and atomic group approval`。下一未完成 Stage 24，下一已批准无，停止。

- 2026-11-04：仅 Stage 24 获批，用户同意三个内部批次连续完成。核实 Stage 23 提交 `e0de43d` 后完成按原文独立恢复、保存返回丢失复核、旧成功／孤立候选保护与按日期未完成查询，保留原项目／schema／财务核算。最终构建、336 项单元／持久化及 5 项不同相关 UI 通过，新增 45 项；保留一次单元目标缺失未执行及重建后完整补跑记录。原有 9 条原文／11 笔交易及空账户／Item 摘要不变。同步 AGENTS，保留主计划与历史；提交说明 `Add Stage 24 deterministic recovery and persistent idempotency safeguards`。下一未完成 Stage 25，下一已批准无，停止。
