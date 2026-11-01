# SimpleLedger（简记）开发进度

最后更新：2026-11-01（Asia/Singapore）

## 当前授权与状态

- 当前请求：用户明确批准仅实现 **Stage 04**；Stage 01、02、03 已由用户验收，Xcode 重启后此前错误消失。
- **下一已批准开发阶段：无。必须等待用户明确批准。**
- 下一未完成阶段：**Stage 05**（手动创建交易并持久保存到本地）；这只是进度提示，不是实现授权。
- 已完成：Stage 01、02、03、04。Stage 04 已完成本次构建与测试；Stage 05–20 尚未开始。
- 历史说明：中文首页和导航是在原 8 阶段计划的 Stage 1 请求下完成的，之后核对为新计划的 Stage 01–03；不是在此前文档请求中推进了多个阶段。应保留已有实现，无需重做。
- Stage 01–03 历史应用实现提交：`3cf8c3a`（`Record verified iPhone scaffold, Chinese home, and placeholder navigation`）。Stage 04 的本地提交随本次文件变更创建，可按提交说明 `Add Stage 04 SwiftData transaction models and persistence tests` 查询。

## 20 个阶段

状态“已完成”表示已有实现及相应验证，不代表后续阶段已获批准。“未开始”阶段均未运行该阶段测试。

| 阶段 | 范围 | 状态 | 构建 / 测试结果 |
| --- | --- | --- | --- |
| 01 | 检查现有 Xcode 项目、核对 iOS 配置、清理模板，保留有效配置 | 已完成（2026-11-01） | iPhone 模拟器构建成功；生成的应用信息确认 iPhone 和简体中文配置 |
| 02 | 极简中文首页、大型输入区、“记一笔”按钮；明确尚未保存 | 已完成（原任务已有实现） | 模拟器构建成功；占位文字、提交提示及输入保留 UI 测试通过；存在布局警告，见 UI-01 |
| 03 | 账本、账户、设置导航及占位页面 | 已完成（原任务已有实现） | 模拟器构建成功；三个目的地往返及输入保留 UI 测试通过 |
| 04 | SwiftData 交易模型、交易类型、分类、整数分 SGD、可选账户、原始输入保留 | 已完成（2026-11-01） | 基线和改动后 iPhone 模拟器构建成功；5 项模型/持久化测试及 2 项现有 UI 测试全部通过 |
| 05 | 手动创建交易并持久保存到本地 | 未开始 | 未运行 |
| 06 | 使用原生控件编辑和删除交易 | 未开始 | 未运行 |
| 07 | 按日期分组的账本列表与交易详情 | 未开始 | 未运行 |
| 08 | 账户模型、创建、重命名、初始余额、账户选择 | 未开始 | 未运行 |
| 09 | 确定性的个人收入、支出与账户余额计算 | 未开始 | 未运行 |
| 10 | 非本人付款、结算信息、内部转账、余额调整 | 未开始 | 未运行 |
| 11 | 财务正确性测试：编辑、删除、账户重分配、转账、重复余额防护 | 未开始 | 未运行 |
| 12 | 使用 Asia/Singapore 日历边界的日、月汇总及分类总额 | 未开始 | 未运行 |
| 13 | 年度汇总、包含起止日期的自定义区间、交易筛选 | 未开始 | 未运行 |
| 14 | OpenAI API key 配置、Keychain、安全存储、可配置模型标识、连接测试 | 未开始 | 未运行 |
| 15 | 结构化输出、严格验证、最小 JSON schema 的 OpenAI 解释服务；暂不自动入账 | 未开始 | 未运行 |
| 16 | 首页接入 AI 解释及本地交易创建；一条输入支持多笔交易 | 未开始 | 未运行 |
| 17 | 歧义检测与人工复核；缺失可选账户不触发复核 | 未开始 | 未运行 |
| 18 | 持久离线输入、待处理队列、安全重试、幂等交易创建 | 未开始 | 未运行 |
| 19 | 指定日期范围的真实 XLSX 导出，包含 Transactions / Summary，兼容 Excel / WPS | 未开始 | 未运行 |
| 20 | 全面回归测试、修复缺陷、界面完善、iPhone 部署说明 | 未开始 | 未运行 |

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
- 构建产生 App Intents 元数据提取跳过警告，原因是项目未依赖 `AppIntents.framework`；本应用当前没有相关功能，构建成功。
- 当前最低 iOS 版本仍为项目原有的 27.2；部署兼容性与真机说明留待 Stage 20 获批后检查。
- 当前 `Item` 仍作为模板模型保留，Stage 04 已新增正式交易模型；尚无用户创建交易的流程。首页输入仅为内存草稿，退出后不保证保留；提交不会处理或保存交易。离线持久输入将在 Stage 18 实现。
- API、Keychain、实际记账、账户计算、汇总与 XLSX 均尚未实现，也未验证。

## 手动验收现有界面

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 确认首页为“简记”，输入区显示“例如：今天中午吃蛋包饭花了5块8”。
3. 输入一句话，点击“完成”收起键盘，再点击“记一笔”；确认明确显示尚未开放、输入尚未保存，关闭提示后文字仍在。
4. 分别点击账本、账户、设置图标，确认占位页面可进入和返回，输入内容仍在。
5. 可在 Xcode 测试导航器运行 `SimpleLedgerUITests`，或使用上述命令复现 2 项 UI 测试。

## 文档维护记录

- 2026-11-01：创建根目录 `AGENTS.md` 与本文件，记录永久约束及 20 阶段状态；仅文档改动，未新增应用功能。核对现有实现和历史构建/测试日志，补记此前未报告的布局警告 UI-01，并检查文档差异；本次不重复运行应用构建或测试。
- 2026-11-01：按用户仅 Stage 04 授权完成交易模型、模拟器构建、5 项模型/持久化测试和 2 项 UI 回归；记录保留的 UI-01，更新下一未完成阶段为 Stage 05，下一已批准阶段为“无”。
- 每次完成一个获批阶段后，必须更新阶段表、变更文件、构建/测试证据、已知问题和验收步骤。阶段完成后将“下一已批准开发阶段”设为“无”，除非用户已明确批准具体的下一阶段。
