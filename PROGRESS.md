# SimpleLedger（简记）开发进度

最后更新：2026-11-01（Asia/Singapore）

## 当前授权与状态

- 当前请求：仅创建项目约定与进度文档，不新增应用功能。
- **下一已批准开发阶段：无。必须等待用户明确批准。**
- 下一未完成阶段：**Stage 04**；这只是进度提示，不是实现授权。
- 已完成：Stage 01、02、03。Stage 04–20 尚未开始。
- 历史说明：中文首页和导航是在原 8 阶段计划的 Stage 1 请求下完成的，之后核对为新计划的 Stage 01–03；不是在本次文档请求中推进了多个阶段。应保留已有实现，无需重做。
- 已验证的应用实现提交：`3cf8c3a`（`Record verified iPhone scaffold, Chinese home, and placeholder navigation`）。

## 20 个阶段

状态“已完成”表示已有实现及相应验证，不代表后续阶段已获批准。“未开始”阶段均未运行该阶段测试。

| 阶段 | 范围 | 状态 | 构建 / 测试结果 |
| --- | --- | --- | --- |
| 01 | 检查现有 Xcode 项目、核对 iOS 配置、清理模板，保留有效配置 | 已完成（2026-11-01） | iPhone 模拟器构建成功；生成的应用信息确认 iPhone 和简体中文配置 |
| 02 | 极简中文首页、大型输入区、“记一笔”按钮；明确尚未保存 | 已完成（原任务已有实现） | 模拟器构建成功；占位文字、提交提示及输入保留 UI 测试通过；存在布局警告，见 UI-01 |
| 03 | 账本、账户、设置导航及占位页面 | 已完成（原任务已有实现） | 模拟器构建成功；三个目的地往返及输入保留 UI 测试通过 |
| 04 | SwiftData 交易模型、交易类型、分类、整数分 SGD、可选账户、原始输入保留 | 未开始 | 未运行 |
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

## 最近一次应用验证：Stage 01–03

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
- 原有 `SimpleLedgerApp.swift` 中的 SwiftData 容器及 `Item.swift` 已保留。

## 已知问题与验证范围

- 已执行的构建和 UI 测试没有发现阻塞性缺陷；不代表已完成全面回归或真机验收。
- **UI-01（待排查）**：两项 UI 测试在聚焦输入区后均记录 `Invalid frame dimension (negative or non-finite).` 运行时布局警告，见历史测试日志第 508、605 行。测试最终通过，但警告根因和实际视觉影响尚未确认。本次仅记录；需要在后续明确获批的修复工作中排查，不能据此自动修改应用。
- 构建产生 App Intents 元数据提取跳过警告，原因是项目未依赖 `AppIntents.framework`；本应用当前没有相关功能，构建成功。
- 当前最低 iOS 版本仍为项目原有的 27.2；部署兼容性与真机说明留待 Stage 20 获批后检查。
- 当前 `Item` 仍是模板模型，没有正式交易模型。首页输入仅为内存草稿，退出后不保证保留；提交不会处理或保存交易。这是当前阶段范围，离线持久输入将在 Stage 18 实现。
- API、Keychain、实际记账、账户计算、汇总与 XLSX 均尚未实现，也未验证。

## 手动验收现有界面

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 确认首页为“简记”，输入区显示“例如：今天中午吃蛋包饭花了5块8”。
3. 输入一句话，点击“完成”收起键盘，再点击“记一笔”；确认明确显示尚未开放、输入尚未保存，关闭提示后文字仍在。
4. 分别点击账本、账户、设置图标，确认占位页面可进入和返回，输入内容仍在。
5. 可在 Xcode 测试导航器运行 `SimpleLedgerUITests`，或使用上述命令复现 2 项 UI 测试。

## 文档维护记录

- 2026-11-01：创建根目录 `AGENTS.md` 与本文件，记录永久约束及 20 阶段状态；仅文档改动，未新增应用功能。核对现有实现和历史构建/测试日志，补记此前未报告的布局警告 UI-01，并检查文档差异；本次不重复运行应用构建或测试。
- 每次完成一个获批阶段后，必须更新阶段表、变更文件、构建/测试证据、已知问题和验收步骤。阶段完成后将“下一已批准开发阶段”设为“无”，除非用户已明确批准具体的下一阶段。
