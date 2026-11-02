# SimpleLedger（简记）开发进度

最后更新：2026-11-02（Asia/Singapore）

## 当前授权与状态

- 当前请求：用户确认 Stage 05 已完成，并明确批准仅实现 **Stage 06**；Stage 06 已完成实现、本次构建与相关测试。
- **下一已批准开发阶段：无。必须等待用户明确批准。**
- 下一未完成阶段：**Stage 07**（按日期分组的账本列表与交易详情）；这只是进度提示，尚未获批。
- 已完成：Stage 01、02、03、04、05、06。Stage 07–20 尚未开始。
- 历史说明：中文首页和导航是在原 8 阶段计划的 Stage 1 请求下完成的，之后核对为新计划的 Stage 01–03；不是在此前文档请求中推进了多个阶段。应保留已有实现，无需重做。
- Stage 01–03 历史应用实现提交：`3cf8c3a`（`Record verified iPhone scaffold, Chinese home, and placeholder navigation`）。Stage 04 本地提交：`1b320b9`（`Add Stage 04 SwiftData transaction models and persistence tests`）。Stage 05 本地提交：`be27f7c`（`Add Stage 05 manual transaction entry and local persistence`）。

## 20 个阶段

状态“已完成”表示已有实现及相应验证，不代表后续阶段已获批准。“未开始”阶段均未运行该阶段测试。

| 阶段 | 范围 | 状态 | 构建 / 测试结果 |
| --- | --- | --- | --- |
| 01 | 检查现有 Xcode 项目、核对 iOS 配置、清理模板，保留有效配置 | 已完成（2026-11-01） | iPhone 模拟器构建成功；生成的应用信息确认 iPhone 和简体中文配置 |
| 02 | 极简中文首页、大型输入区、“记一笔”按钮；明确尚未保存 | 已完成（原任务已有实现） | 模拟器构建成功；占位文字、提交提示及输入保留 UI 测试通过；存在布局警告，见 UI-01 |
| 03 | 账本、账户、设置导航及占位页面 | 已完成（原任务已有实现） | 模拟器构建成功；三个目的地往返及输入保留 UI 测试通过 |
| 04 | SwiftData 交易模型、交易类型、分类、整数分 SGD、可选账户、原始输入保留 | 已完成（2026-11-01） | 基线和改动后 iPhone 模拟器构建成功；5 项模型/持久化测试及 2 项现有 UI 测试全部通过 |
| 05 | 手动创建交易并持久保存到本地 | 已完成（2026-11-02） | 本次 iPhone 模拟器构建成功；13 项单元／持久化与 4 项 UI 测试最终均通过（1 项 UI 修正后单独重跑） |
| 06 | 使用原生控件编辑和删除交易 | 已完成（2026-11-02） | 本次 iPhone 模拟器构建成功；20 项单元／持久化与 5 项 UI 测试最终均通过（新增 UI 修正控件定位后单独重跑） |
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
- 未实现 Stage 06–20 功能。首页自然语言输入仍是内存草稿，“记一笔”不会解释或保存交易。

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
- 构建产生 App Intents 元数据提取跳过警告，原因是项目未依赖 `AppIntents.framework`；本应用当前没有相关功能，构建成功。
- 当前最低 iOS 版本仍为项目原有的 27.2；部署兼容性与真机说明留待 Stage 20 获批后检查。
- 当前 `Item` 仍作为模板模型保留，Stage 04 的正式交易模型用于 Stage 05 手动保存及 Stage 06 编辑／删除流程。首页自然语言输入仅为内存草稿，退出后不保证保留；“记一笔”不会处理或保存该输入。离线持久输入将在 Stage 18 实现。
- 手动收支保存及 Stage 05 相关测试已完成；Stage 06 编辑／删除及相关测试已完成。API、Keychain、账户计算、汇总与 XLSX 均尚未实现，也未验证。

## 手动验收现有界面

1. 在 Xcode 打开现有 `SimpleLedger.xcodeproj`，选择 `SimpleLedger` scheme 和 iPhone 模拟器，按 `⌘R`。
2. 确认首页为“简记”，输入区显示“例如：今天中午吃蛋包饭花了5块8”。
3. 输入一句话，点击“完成”收起键盘，再点击“记一笔”；确认明确显示尚未开放、输入尚未保存，关闭提示后文字仍在。
4. 分别点击账本、账户、设置图标，确认占位页面可进入和返回，输入内容仍在。
5. 可在 Xcode 测试导航器运行 `SimpleLedgerUITests`；原 2 项首页／导航及 Stage 05 的 2 项手动记账测试继续保留，Stage 06 新增 1 项编辑／删除测试。

## 文档维护记录

- 2026-11-01：创建根目录 `AGENTS.md` 与本文件，记录永久约束及 20 阶段状态；仅文档改动，未新增应用功能。核对现有实现和历史构建/测试日志，补记此前未报告的布局警告 UI-01，并检查文档差异；本次不重复运行应用构建或测试。
- 2026-11-01：按用户仅 Stage 04 授权完成交易模型、模拟器构建、5 项模型/持久化测试和 2 项 UI 回归；记录保留的 UI-01，更新下一未完成阶段为 Stage 05，下一已批准阶段为“无”。
- 2026-11-02：按用户仅 Stage 05 授权实现手动创建、精确整数分金额、本地保存与只读验证；应用构建通过，测试编译及界面测试输入方式已修正，13 项单元／持久化与 4 项 UI 测试最终均通过。下一未完成阶段为 Stage 06，下一已批准阶段为“无”；Stage 06 未开始。
- 2026-11-02：按用户仅 Stage 06 授权实现共用编辑表单、按原 ID 更新和确认删除；应用构建通过，20 项单元／持久化及 5 项 UI 测试最终均通过；新增 UI 测试已适配系统确认弹出框后单独重跑。补充 Stage 05 本地提交并修正遗留的测试等待表述。下一未完成阶段为 Stage 07，下一已批准阶段为“无”；Stage 07 未开始。
- 每次完成一个获批阶段后，必须更新阶段表、变更文件、构建/测试证据、已知问题和验收步骤。阶段完成后将“下一已批准开发阶段”设为“无”，除非用户已明确批准具体的下一阶段。
