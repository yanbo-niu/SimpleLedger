<!-- HANDOFF FOR MAIN CLAUDE CHAT -->
- Project: SimpleLedger (简记), native iPhone app, SwiftUI/SwiftData; repo github.com/yanbo-niu/SimpleLedger
- Updated: 2026-12-27
- Overall status: v3.10 released; chat-style redesign (Design/UI-Chat-2026-12) stage 1 of 4 done, not accepted, not merged
- Version / branch / last commit: 3.10 (no bump) / `chat-interface` / stage 1 code `f8768b2`, then a docs commit
- Just done: Settings has a permanent 界面 choice, Classic (default) or Beta; Beta has four bottom entries and a chat page: send, transcribe, result card, agree / disagree, correct one record, recorded, 10 s undo
- Not in stage 1: asking for missing details one by one, records made with "+" staying in the chat (both stage 2); the "more" button; anything in DESIGN_CHAT_MORE.md (native tab bar in two glass blocks, choose how to transcribe, light colours, other pages)
- Tests run + result: 165 related unit tests, 6 new chat UI tests and 59 classic UI tests pass; 3 classic UI tests failed first and passed on rerun (2 after a test fix); full suite not run
- Open bugs that matter: at the largest accessibility text size the date in the fare entry sheet runs past the screen edge
- Waiting on user: look at stage 1; approve the proposed wording for PROJECT_PLAN.txt and AGENTS.md; reinstall before 2027-01-02 (signing expires)
- Next approved step: none (stage 2 needs the user's OK)
- Public-facing changes (GitHub / README / demo): none
<!-- END HANDOFF -->

# SimpleLedger（简记）开发进度

最后更新：2026-12-27（Asia/Singapore）
写法规范见 `AGENTS.md`「progress.md 编写规范」。2026-11-13 整理前的完整原文（逐阶段测试日志、失败／补跑细节、手动验收步骤）保存在 [PROGRESS.backup.md](PROGRESS.backup.md)，需要查细节时去那里找。

---

## ① 当前状态

- **当前版本：v3.10（晚间交通费提醒和首页补记卡片）**，2026-12-27 在分支 `release-3.10`（从 main `f53f012` 拉出）完成，同日覆盖安装到用户 iPhone，合并 main、打标签 `v3.10`、上传 GitHub；见 ③ v3.10。
- **上一版 v3.9（账户页遮挡修复）**，2026-12-26 完成（分支 `fix-account-keyboard`，从 main `08ba6d0` 拉出），同日合并 main（`6319644`）、打标签 `v3.9`、上传 GitHub；手机上装的是同一修复、版本号仍显示 3.8，见 ③ v3.9。
- **上一版 v3.8（修改未转录的原文）**，2026-12-25 在分支 `release-3.8`（从 main `5f3eece` 拉出）完成，同日全量测试后合并 main（`e605c00`）、打标签 `v3.8`、上传 GitHub；见 ③ v3.8。之后在分支 `fix-account-keyboard` 修了新建账户页的遮挡（`825a32a`），2026-12-26 覆盖安装到用户 iPhone，用户确认数据都在；后来作为 v3.9 发布。
- 更早 **v3.7（「其他 AI」提示词整理）**，2026-12-25 在分支 `release-3.7`（从 main `46e6723` 拉出）完成，同日全量测试后合并 main（`ab665d0`）、打标签 `v3.7`、上传 GitHub；未装手机（手机上仍是 3.6），见 ③ v3.7。
- **上一版 v3.6（备份恢复、账本搜索、导入防重复等五项升级；日期按手机时间）**，2026-12-22 在分支 `release-3.6`（从 `release-3.5` 拉出）完成，提交 `76218f4`～`a15f91e`，2026-12-22 已覆盖安装到用户 iPhone；同日用户要求发布，已合并 main（`1210e2f`）、打标签 `v3.6` 并上传 GitHub，见 ③ v3.6。上一版 v3.5，2026-12-22 在分支 `release-3.5`（从 `release-3.4` 的 `5892cff` 拉出）完成，提交 `c6741a1`～`dbf872e`，未装到手机，未合并 main，见 ③ v3.5。上一版 v3.4，2026-12-21 在分支 `release-3.4`（从 `release-3.3` 的 `ac04e7d` 拉出）完成，提交 `d009ae3`，2026-12-22 已覆盖安装到用户 iPhone、等用户检查，未合并 main，见 ③ v3.4。上一版 v3.3（中文界面审查与修正）2026-12-18 在分支 `release-3.3`（从 `release-3.2` 的 `e985b4c` 拉出）完成，提交 `1497789`、`f15304f`，2026-12-18 已覆盖安装到用户 iPhone、等用户检查，未合并 main，见 ③ v3.3。上一版 v3.2 在分支 `release-3.2`（`2b8325f`），2026-12-17 已装到用户 iPhone、等用户检查。v3.2～v3.5 随 v3.6 一起进 main。v3.1：2026-12-13 用户真机验证通过，main 快进到 `release-3.1` 的发布提交并打标签 `v3.1`。上一版 v3.0（标签 `v3.0`，`193ddea`）。2.x 线停在 v2.12（`2.10-cleanup`，`b2f30db`）；回退点标签 `v2.12-before-3.0`（`b0e0cb2`）、`v2.9-before-2.10`（`50b2ca3`）。
- 远程：本地仓库没有配置远程。GitHub 公开仓库 `github.com/yanbo-niu/SimpleLedger`（无开源许可）用 `scripts/publish_github.sh` 在临时副本里上传为 GitHub 的 `main`（提交邮箱换成隐私邮箱，GitHub 上的提交号与本地不同）；3.0 时上传 `multi-currency-3.0`，3.1 起用 `PUBLISH_BRANCH=main` 上传 main。GitHub 上有附注标签 `v3.0`（`8d2c56a`）、`v3.1`（`6fb5c63`）、`v3.6`（`ce68818`）、`v3.7`（`a6cd864`）、`v3.8`（`ea0c7c6`）。
- 正在做：聊天界面改版，阶段 1 在分支 `chat-interface` 完成（未合并、未装手机），等用户看；见 ②「聊天界面进度」。下一已批准阶段：无。
- 之前：v3.1 分 4 个阶段在分支 `release-3.1` 开发（从 main `21cf1db` 拉出），过程见 ②「v3.1 进度」。
- 权威文档：需求和规则 `PROJECT_PLAN.txt`（Version 4.8）；工作方式、数据红线、代码结构 `AGENTS.md`（2026-11-18 重写，之后追加第十节 3.0、第十一节交接摘要）；真机安装 [DEVICE_DEPLOYMENT.md](DEVICE_DEPLOYMENT.md)（2026-12-09 缩成短安装说明，验收步骤看 ② 真机清单）。
- 项目结构：应用在 `SimpleLedger/`（目录说明见 `AGENTS.md` 第五节），单元测试 `SimpleLedgerTests/`，UI 测试 `SimpleLedgerUITests/`；SwiftData 六个实体，3.0 起用版本化迁移（`SchemaV1`→`V2`→`V3`），容器存储位置和 Bundle ID 不变。
- 手机：2026-12-06 起只有 3.0（正式 ID `com.personal.SimpleLedger`，2.12 和 Beta 已按用户确认删除，从空账本开始）；12-09 覆盖安装了含英文界面的 3.0（`c833650` 的代码）；12-13 前覆盖安装了 3.1 并验证通过；12-14 安装前查手机显示仍是 3.0，用户要求后用 Release 版（`89aa4ba` 的代码）覆盖安装，装后显示 3.1。之后覆盖安装必须保留数据（不先卸载）。

## ② 待办 / 进行中

- [ ] v3.10 真机未实测（用户 2026-12-27 决定不再检查、按通过处理）：“今天没坐车”、首页卡片补记、早上 8 点提醒；日常使用时留意。提醒时间要由用户改回 22:00，并删掉测试记录。
- [ ] v3.2 真机验证：编辑候选把一笔新币支出改成用人民币的“其他”账户付、填实际扣款、确认后账户按人民币减少；AI 转录“吃咖喱饭花了8新币 但是是用微信付的款 付了41.33元人民币”直接得到两个金额（真实 AI，未测）。
- [ ] v3.3 真机验证：手动记账选人民币的“其他”账户付新币、当场填实际扣款，保存后不进待补充、账户按人民币减少；小屏首页“历史记录”一行不被“＋”挡住。
- [ ] v3.4 真机验证：主页输入框灰色提示完整显示、开始输入即消失；「其他 AI」复制的提示词交给 ChatGPT／Claude，“两个人吃麻辣香锅花了9.3”得到一笔 9.3、不问份额（真实 AI，未测）。
- [ ] v3.5 真机验证：重新复制「其他 AI」提示词，用“吃咖喱饭花了8新币 用微信付了41.33元人民币”得到两个金额、确认后微信按人民币减少；主页输入时“请写上”一行还在；兑换／转账先填金额再改币种，“到”变空。
- [ ] v3.6 真机验证：备份到「文件」并预览里面的数量；搜索、导入撤销、取消提醒；每日提醒按手机时间送达。
- [ ] v3.8 真机验证：修改一条原文后保存、取消；改失败的记录后红字消失、能转录；复制「其他 AI」提示词后改原文，旧结果被跳过并有提示；重新复制后能正常加入（真实 AI 是否照抄变长的编号，未测）。
- [ ] 手机签名 2027-01-02 到期，到期后 App 打不开，需在那之前连电脑再覆盖安装一次，不删除旧版。手机上现在是 3.10，用同一签名，也是 2027-01-02 到期。
- [ ] v3.7 真机验证：重新复制「其他 AI」提示词交给 Gemini，粘贴回来后日期、标题、店名都在对的位置；一条原文写几笔、用不同账户、其中一笔没写账户时会问；更新日志显示 3.7。

### 聊天界面进度（版本号由用户定）

- 范围：`Design/UI-Chat-2026-12/DESIGN_CHAT.md`：记录页改成聊天、底部四个入口；分阶段 0～4，每阶段做完停下等用户确认。
- 2026-12-27：阶段 0 只读检查完成并汇报，没有改代码，没有跑测试。
- 结论：不需要改数据模型；问答、回复关系和卡片分组另存本机小文件，并加进备份和恢复。
- 结论：现在没写账户不算缺项、直接记“未指定”，设计稿要问账户是新规则，和 `PROJECT_PLAN.txt` 第八节不同，等用户决定。
- 结论：长按撤回要放开 10 秒限制，“退回未转录”要新写；都和 `PROJECT_PLAN.txt` 的撤销规则不同，等用户决定。
- 2026-12-27：用户回答 6 项决定（见 ⑤「聊天界面」）；设计文件夹已提交（`bdcfb00`）；阶段 1 在分支 `chat-interface`（从 main `3da85b5` 拉出）完成，提交 `f8768b2`。
- 阶段 1 做了：设置最上面新增「界面」，可选经典版（默认）和 Beta 版，马上切换、停留在设置页（`Settings/InterfaceStyle.swift`，新偏好键 `interface.style`）。
- 阶段 1 做了：Beta 版的四个入口和聊天页（`Features/Chat/`，读取在 `RawEntries/ChatTimeline.swift`）：发送、转录全部未转录的、停止、失败原因、结果卡片、同意／不同意、改一笔、已记、10 秒撤销、旧记录分批往上翻。
- 阶段 1 做了：缺信息的那一笔用橙色字写明缺什么，点它打开现有的编辑页；代付、兑换／转账也打开编辑页。
- 阶段 1 做了：Beta 版里点转录完成通知、每日提醒里的“查看记录”、「其他 AI」加入记录后，都打开聊天页。
- 阶段 1 没做：聊天里点「＋」记的账只弹一下“已记 1 笔”，不会留在聊天里，要等阶段 2 的聊天小文件；“更多”按钮没有放，菜单内容在补充设计里才有。
- 阶段 1 暂用：浅色先用系统的对应颜色；补充设计里已有浅色配色，还没照做。
- 补充设计 `DESIGN_CHAT_MORE.md`（阶段 1 期间新增，写明阶段 1 不用做，用户还没逐页确认）：底栏改成两块玻璃和系统 `TabView`、点「转录」先选方式、浅色、英文、其余页面；都没做。
- 阶段 1 测试：新增 `ReleaseChatTests` 10 项、`ReleaseChatUITests` 6 项都通过（含 100 条旧记录往上翻、英文、最大字号）；首轮有失败：点「金额」键盘不弹出、旧记录多时打开空白、最大字号输入框被挤没，都已修；其余是测试写法问题。
- 阶段 1 测试：相关单元测试 15 个套件 165 项通过；正式版编译通过，零新增警告。
- 阶段 1 测试：经典版相关界面测试 59 项，首轮 56 项通过、3 项失败；2 项是设置页变长、测试要多滑一下（`Release310TransportReminderUITests` 已改），1 项是系统保存窗口停在文件夹页（换模拟器重跑通过）。全量未跑。
- 阶段 1 未验证：真机、真实 AI、后台转录完成后点通知。
- 下一步：等用户看阶段 1，并确认 `PROJECT_PLAN.txt` 和 `AGENTS.md` 的修改文字；同意后做阶段 2。

### v3.10 进度

- 范围：用户 2026-12-26 的任务说明：晚间交通费通知、首页补记卡片、设置区块；不改数据模型。分 3 阶段，每阶段完成后停下等用户确认。
- 2026-12-26：阶段 0 只读检查完成并汇报，4 项决定用户全部按推荐（见 ⑤ v3.10）。
- 2026-12-27：阶段 1 完成（逻辑、设置、通知；首页未动），提交 `3de7437`。
- 阶段 1 做了：漏记判断 `Transactions/TransportFareDays.swift`（有“交通”个人支出即算已记；往前看 3 天，不早于开启那天）。
- 阶段 1 做了：通知金额识别 `TransportFareAmount.swift`（只认数字和该账户币种的叫法，看不准就拒绝）和保存 `TransportFareSaver.swift`（沿用 `ManualTransactionSaver` 和余额检查，同一次回复只存一笔）。
- 阶段 1 做了：`Notifications/TransportReminder*.swift`：提前排 14 天，已记或“没坐车”的日子取消；回复时 App 没开也能打开同一个数据库保存；没存成功会发提醒并保留填写的内容。
- 阶段 1 做了：设置新增「交通费提醒」（开关、时间、默认账户）；默认关闭。
- 阶段 1 做了：早上 8 点提醒改为提前排 45 天，仍能读 3.9 存下的 60 天安排。
- 阶段 1 暂用：点通知打开的是普通记账页（已填好日期、分类、账户、金额），已在阶段 2 换成小的补记页。
- 阶段 1 测试：相关单元测试 13 个套件 150 项通过（含新的 `Release310Tests`、每日提醒、备份恢复、英文翻译）；正式版编译通过，零新增警告。首轮 2 项失败，都是测试写法问题（一项仍按 60 天算，一项拿空文字比较），改后通过。
- 阶段 1 测试：界面测试 7 项最后都通过；其中 `testDefaultEnableChangeTimeDisableAndRelaunch` 和新的 `testDeniedPermissionIsExplained` 各失败过 1 次（点开关没点上），前者重跑 2 次通过，后者改成等列表停稳再点后重跑 2 次通过。
- 阶段 1 测试：模拟器里关掉 App 后真实回复通知：3,2 入账 SGD 3.20；abc 和余额不足不入账并发提醒，点开金额已填好；“今天没坐车”不入账。全量未跑。
- 2026-12-27：阶段 2 完成（首页补记卡片和小补记页），提交 `5d50bf8`。
- 阶段 2 做了：首页最底部新增卡片（如“昨天的交通费还没记”），从最早的漏记日开始、一次一天；右侧避开“＋”，大字号时排在“＋”下面。
- 阶段 2 做了：小补记页 `Features/Home/TransportFareEntryView.swift`：金额、账户、日期、“那天没坐车”，保存和检查与通知回复同一套代码；点通知也打开它。
- 阶段 2 做了：当天已有交通费时先问是否再记一笔；填了金额没保存就关闭或点“没坐车”，先问是否放弃。
- 阶段 2 做了：App 开着时到了提醒时间，当天的卡片自动出现；补记后首页“昨天”一行随之更新。
- 阶段 2 测试：相关单元测试 6 个套件 111 项通过。
- 阶段 2 测试：界面测试 8 项最后都通过（新增 `Release310TransportCardUITests` 3 项，另有设置 2 项、首页布局、手动记账、最大字号各 1 项）；新增的首轮有 2 项失败，都是测试输入方式问题（光标位置、软键盘没弹出），改后重跑通过。
- 阶段 2 测试：逐一比对原有首页控件的位置，有无卡片完全一致；中文、英文、最大字号截图已看。全量未跑。
- 未验证：真机、手机锁定时回复、最小尺寸 iPhone。
- 2026-12-27：阶段 3 的版本号、更新日志和安装包完成，提交 `60d3c70`；真机检查待做，清单见上面 ②。
- 2026-12-27：`transportReminder.state` 已登记到 `AGENTS.md` 第四节（用户同意）；v3.10 全部完成。

### v3.7 进度

- 范围：用户 2026-12-25 的任务说明：只整理「其他 AI」提示词（单一英文、更短、无矛盾、准确率不降）；App 内提示词和 API 不动。分 3 阶段，阶段 1 后停下等批准。
- 2026-12-25：阶段 1 完成（检查和测试题，没改 App 代码），提交 `a49f1a2`。
- 阶段 1 做了：量出现有提示词不含原文 6170 字符，约 1700～2000 token（估算）；列出矛盾、重复和歧义，已向用户汇报。
- 阶段 1 做了：测试题 `Fixtures/other-ai-eval-3.7.json` 共 54 条（旧 20 句补账户，新增普通 26 条、应提问 8 条），`ai-eval-3.0.json` 未动。
- 阶段 1 做了：评分 `Release37OtherAIEvalTests`，回复走真实的 `OtherAICSVReader` 和 `OtherAIImport`；也能生成给用户粘贴的提示词文件。
- 阶段 1 测试：首轮编译错误 1 处，改后 3 项通过；只证明标准答案能被 App 正确读取，未经真实 AI 验证。
- 2026-12-25：用户暂按推荐接受标准答案和 6 个决定（同一原文只写一个账户则全用它；答不出账户就留空；单独的 $／¥ 照抄；AA 总额照记；还朋友垫的钱记资金往来；CSV 放进一个代码框），实际使用发现不对再调整。
- 2026-12-25：阶段 2 新提示词写好，提交 `37b5742`：说明全用英文、分段、每条规则一处；固定部分 6170→4476 字符；去掉“现在在哪”“今天日期”；`BookkeepingConventions` 只改注释，App 内提示词未动。
- 阶段 2 做了：第 1 批文件在 `PromptTests-3.7/`（旧、新各 2 份，加固定的第二条消息）；用户的回复放 `replies/`，用 `Release37OtherAIEvalTests` 的 `scoreReplies` 评分。
- 阶段 2 测试：相关 7 个套件 55 项，首轮 4 项测试失败（3 项因模拟器是英文界面，1 项是新检查误把标题里的“·”当中文）；改检查并用中文界面重跑，55 项通过。全量未跑，真实 AI 未验证。
- 2026-12-25：用户改为让我直接操作电脑上的 Gemini App（工作账号，模型选择保持 Auto），不再由用户转交；回复原文存 `PromptTests-3.7/replies/batch1～3/`。
- 第 1 批（旧、新各一轮）：普通题旧 35/46、新 2/46；新版失败原因是 Gemini 少数一个空格子，日期错列；两版都漏问“理发”的账户。
- 第 2 批（只跑了普通题）：改为每格加引号、按类型给固定行样式、日期必写后 46/46；但 2 条带店名的多写一格，标题变成日期，原评分没查出来。
- 评分补了“标题错位”一项并重算：旧版普通题 51/52 行错位。旧版不写日期，所以多数错位没有扣分。
- 第 3 批（最终提示词完整一轮），提交 `b936557`：普通 46/46，追问 8 条全问到（多问 1 句“宵夜”），回答后 8/8，标题错位 0/61，分类 48/50（与旧版相同）。
- 最终提示词固定部分 5390 字符（旧 6170，第 1 批时 4476）；加长的是行样式和带店名的虚构示例。
- 阶段 2 测试：最终提示词相关 5 个套件 46 项通过。全量和 UI 测试未跑。
- 2026-12-25：Claude 复查（用户让我操作 Chrome 里的 claude.ai，无痕对话，Opus 5.6 中等，只测最终新提示词）：普通 46/46，8 条追问不多不少，回答后 8/8，分类 50/50，标题错位 0/61；回复存 `PromptTests-3.7/replies/claude/`。
- 未验证：ChatGPT；旧提示词没在 Claude 上测；每版只跑一轮，Gemini 的 Auto 可能换模型。
- 2026-12-25：阶段 3 完成（升 3.7、中英文更新日志、相关测试），提交 `f1401cb`；三个阶段全部完成，汇总见 ③ v3.7。
- 更正：阶段 2 报告的相关测试（46 项等）没有包含 3.6 的 5 个套件，因为测试名写错没匹配上；阶段 3 已补跑通过。

### v3.1 进度

- 范围：按用户 2026-12-12 的任务说明和 `Design/UI-3.1/DESIGN_3.1.md`（顶部“Revision 2026-12-12”优先，设计稿 02、03、04 作废，用 06a–06c）做两项：「其他 AI」转录、按原文记账一次记多笔。分 4 阶段，每阶段完成后停下等用户口令。
- 2026-12-12：开工前检查并向用户汇报冲突、风险和 8 项决定，用户回复“全部按推荐”（见 ⑤ v3.1）。
- 2026-12-12：新建分支 `release-3.1`；单独提交用户的设计稿 `Design/UI-3.1/`（`4d8334d`）。
- 2026-12-12：阶段 1 完成（只写逻辑，不动界面），提交 `03ea6bf`。
- 阶段 1 做了：记账习惯 R1、R2 抽到 `Parsing/BookkeepingConventions.swift`，App 内提示词改为引用它，内容一字不变，仍是 1.2。
- 阶段 1 做了：「其他 AI」提示词 `Parsing/OtherAIPrompt.swift`（英文，由当前数据生成：账户名／类型／币种／主币种，不带余额；全部分类；币种表；所在地和今天日期；原文带编号、保存时间和地点；先问再输出的规则原句；共用的 R1、R2）。
- 阶段 1 做了：CSV 列和原文编号 `Parsing/OtherAICSVFormat.swift`：13 列，必需的只有 source_id、type、amount；类型 expense／income／transfer／fund_out／fund_in；原文编号是“N＋原文 UUID 开头 6 位”（有重复就加长），由原文本身决定，不另存对应表。
- 阶段 1 做了：读粘贴内容 `Parsing/OtherAICSVReader.swift`：去掉代码块标记、前后说明文字和空行，列名不分大小写、顺序不限、可以少列；剪贴板里还是提示词本身时不读。
- 阶段 1 做了：存成待确认 `Transcription/OtherAIImport.swift`：按原文分组，拼成和 AI 返回同样的结构，走 App 内同一套校验（币种仍由代码判断、缺分类记“其他”、兑换／转账两端、资金往来没账户等）；原文移到待确认，不生成交易、不动余额；一次粘贴全部存或全不存。
- 阶段 1 做了：编号找不到、原文已不在未转录（待确认、已入账、正在转录）的行跳过并计数；表外币种的原文整条不加入、留在未转录；账户、分类对不上先记未指定／其他并加提醒，日期读不出用原文保存日并加提醒（3 句新的候选提醒，中英文）。
- 阶段 1 测试：新增 `Release31Tests` 13 项一次通过；改了 `ParsingContract`，相关旧套件 `Release30PromptV1Tests`、`Release30ParsingTests`、`ParsingCandidateTests` 与新套件共 70 项通过。首次编译 4 处类型错误、3 个新警告，改后零新增警告。全量未跑。
- 2026-12-12：阶段 2 完成（界面），提交 `6632b90`。
- 阶段 2 做了：历史记录「未转录」底部“全部转录”左边加玻璃按钮「其他 AI」，选择模式里在删除和“AI 转录 N 条”之间也有一个，只管选中的；轻点把提示词复制到剪贴板，按钮变“✓ 已复制提示词”3 秒，排版不动。
- 阶段 2 做了：复制后 30 分钟内，每次回到 App 看一次剪贴板（同一次内容只读一次，过期不读，不绕过系统“允许粘贴”）；关掉 App 再打开也接着等（`Transcription/OtherAIWaiting.swift`，UserDefaults 键 `otherAI.waiting`）。
- 阶段 2 做了：内容对 → 加入待确认、自动打开历史记录并切到「待确认」，提示“已加入待确认 N 笔，原文已转录”（有跳过／币种不支持也写上），等待结束；内容不对 → 橙色提示“剪贴板里的内容不是简记要的格式，没有加入任何记录。”，继续等。
- 阶段 2 做了：设置 › 导入改成两块：「从文件导入」（原来的流程不变）和「从剪贴板粘贴」（不用等待，结果和上面一样）；说明文字改写。
- 阶段 2 做了：底部按钮按宽度自动排：放得下就一行；文字很长或字号很大时「其他 AI」单独一行（首轮截图发现双倍长度文字时“全部转录”被挤成一条竖线，已修）。
- 阶段 2 做了：调试版假剪贴板 `DebugSupport/Stage32OtherAITestSupport.swift`（启动参数 `-stage32-clipboard-return`），UI 测试不碰系统剪贴板。
- 阶段 2 测试：`Release31Tests` 加到 19 项，首轮 1 项失败（测试按中文写死，模拟器是英文；改测试后 19 项通过）；新增 `Release31OtherAIUITests` 3 项一次通过；相关旧 UI 测试 `CandidateApprovalUITests`、`Release30ImportUITests`、`Release30LocalizationUITests`、`TranscriptionUITests`、`SimpleLedgerUITests`、`Release30ManualFillUITests` 共 29 项一次通过；改排版后重跑新 UI 测试 3 项和英文／双倍长度截图 2 项通过；零新增警告。全量未跑。
- 未验证：真机上系统“允许粘贴”弹窗、真实 AI 回的 CSV。
- 2026-12-12：用户同意，AGENTS 第四节登记 UserDefaults 键 `otherAI.waiting`（提交 `5787d91`）。
- 2026-12-12：阶段 3 完成（按原文记账一次记多笔），提交 `ab7b051`。
- 阶段 3 做了：「按原文记账」改成新页面 `Features/Transactions/NoteEntriesView.swift`：原文卡片固定在顶部（超过 3 行有“全文／收起”），下面是一笔或多笔，底部「再加一笔」；多笔时只展开一笔，其余折叠成一行摘要（支出 SGD 6.50 · 正餐 · 未指定），第 2 笔起可直接删除；保存按钮写“保存（N 笔）”。
- 阶段 3 做了：每笔的分类、支付方式一开始都是空的，必须选（“未指定”也算选了）；金额、分类、内容、支付方式缺一项就不保存，第一笔缺项的自动展开并滚到那里，红字“还差：…”，缺的行和支付方式标红；改好一项红色就消失一项。首页“+”记账不变。
- 阶段 3 做了：多笔一次保存 `Transactions/NoteEntries.swift`（`NoteEntriesSaver`）：每笔一条交易，原文一张收据里放全部，移到「已入账」；任何一笔有问题（余额会变负、账户不对、原文已被别处处理）就一笔都不存；几笔都要给同一账户加同一币种时只加一次。
- 阶段 3 做了：为了让三个地方共用，把记账表单从 `ManualTransactionView.swift`（716 行→180 行）原样搬到 `ManualEntrySections.swift`，账户选择的几个小函数搬到 `Transactions/ManualTransactionDraft+Accounts.swift`；兑换／转账的保存拆出 `ExchangeSaver.makeTransfer` 供多笔保存调用；`RawEntryManualPosting.attach` 支持多笔。不改数据模型。
- 阶段 3 和设计稿的不同：设计稿必填只有金额、分类、支付方式，3.0 起“内容”本来就必填，这次保留必填并一起列进“还差”；展开的那一笔用表单分组和带编号的标题行表示，没有画设计稿那种外框。
- 阶段 3 测试：`Release31Tests` 加 7 项共 26 项通过；相关旧单元测试 `Release30ManualFillTests`、`Release30TransferTests`、`ManualTransactionTests`、`Release30EntryTests` 首轮 3 处失败，都是模拟器用英文跑、测试里写死中文（改动前就这样）；用中文重跑这 5 个套件 56 项全部通过。
- 阶段 3 测试：新增 `Release31NoteEntriesUITests` 1 项；`Release30ManualFillUITests` 改为也选分类和支付方式。前几轮失败都是测试问题：分类名写错（应为“日常购物”）、“再加一笔”在页面底部要先滑到、被固定原文卡片挡住的行要先滑开（共用的 `chooseManualPayment` 也加了这一步），另外修了一处页面问题（“还差”被标题行的辅助标签盖住，测试找不到）；改后通过。
- 阶段 3 测试：共用表单相关的旧 UI 测试 14 个套件 47 项一次通过（`SimpleLedgerUITests`、`AccountManagementUITests`、`Release30EntryUITests`、`Release30LocalizationUITests` 等）；截图看过单笔缺项、第 2 笔缺项、滚动后原文仍在顶部三种画面。零新增警告。全量未跑。
- 未验证：真机。
- 2026-12-12：阶段 4 完成（版本号 3.1、更新日志、文档），提交 `96ae327`。
- 2026-12-13：用户告知真机验证通过（清单 5 项，未逐项说明结果），要求合并 main、打标签、上传 GitHub；结果见 ③ v3.1。

### v3.0 进度

- 范围：按 `Design/UI-3.0-MultiCurrency/`（START_3.0_PROMPT 裁决表 > SPEC_3.0 > PROPOSAL_3.0）做多币种，分阶段 1–5；完成后不合并主分支，等用户验收。
- 2026-11-19：设计资料提交 `b0e0cb2`（在 `2.10-cleanup` 上，纯文档）；打标签 `v2.12-before-3.0`；新建分支 `multi-currency-3.0`。
- 2026-11-19：阶段 0 审计完成并向用户汇报，9 项决定用户全部选推荐（见 ⑤ v3.0）。
- 2026-11-19：写出 `Design/UI-3.0-MultiCurrency/PLAN_3.0_DATA_MIGRATION.md`（数据模型和迁移）、`PLAN_3.0_IMPLEMENTATION.md`（分阶段和按界面的计划、测试）。
- 2026-11-19：用户确认两份方案及末尾 2 个问题（按推荐：账本保留“昨天”；历史记录用浅灰小字“N 条待处理”），授权开始阶段 1。
- 2026-11-19：**阶段 1 暂停（用户要求，等口令再继续）**。已完成只读分析，尚未改任何代码；暂停点提交号见本条所在提交。
- 阶段 1 分析结论：现有容器没用版本化迁移；六个实体的存储字段自 `658ba17`（v1.6，2026-11-05）起未变，所以所有 2.x 手机的库都等于“第 1 版”。
- 阶段 1 分析结论：工程是 Xcode 27 新格式（`project.xcproj`，按文件夹自动收录），新文件和测试资源放进对应文件夹即可。
- 阶段 1 做法①：先在标签 `v2.12-before-3.0` 的临时 worktree 里用 2.12 原代码生成一个真实旧库（各类交易、负余额、原文、候选），存为测试资源，迁移测试用它，不用手抄的旧结构冒充。
- 阶段 1 做法②：启动时先读库文件的版本信息：已是第 2 版直接打开；是第 1 版则快照→用第 1 版只读清点→原地轻量迁移→再清点核对，不一致就用快照换回并显示说明页；两版都不是则不动库、显示“无法打开本机数据”。
- 阶段 1 做法③：新栏位名：账户 `currencyCodeRaw`／`accountGroupID`／`primaryCurrencyCodeRaw`／`deletedAt`；交易 `currencyCodeRaw`／`locationCodeRaw`／`crossCurrencySlot`／`crossCurrencyFilledAt`；原文、候选组 `locationCodeRaw`；候选 `currencyCodeRaw`。
- 阶段 1 做法④：分组号 = `accountGroupID ?? id`（旧账户就是自己一组）；选账户的地方只列未删除的 SGD 行，账户名查询包含已删除行，核算包含全部行。
- 阶段 1 范围补充：本阶段交易仍只有 SGD，余额调整只对 SGD 行开放；非 SGD 行只能通过初始余额设置，记账和调整留到阶段 2。编辑页按设计稿去掉“负余额”开关，已有负初始余额不改动则照原样保留。
- 2026-11-19：用户口令“继续”，阶段 1 完成，提交 `d03a87f`。
- 阶段 1 做了：用 2.12 原代码生成真实旧库，存为 `SimpleLedgerTests/Fixtures/v2.12-real.store`（4 个账户、10 笔各类交易含负余额和人民币支付、4 条原文、2 个候选组）。
- 阶段 1 做了：币种表／所在地表 `Models/CurrencyTable.swift`（SGD、JPY、CNY；新加坡、日本、中国；醒目注释）；`SGDAmount` 改名 `Money`，解析和显示带币种、小数位读表；新增 `MoneyText`（币种代码小一号次要色）。
- 阶段 1 做了：数据库第 1 版（`Models/SchemaV1.swift`，冻结的 2.x 结构）、第 2 版和迁移计划（`Models/SchemaV2.swift`）；新栏位全部可空，按 ② 做法③命名。
- 阶段 1 做了：启动升级 `Finance/StoreUpgrader.swift`＋快照 `StoreSnapshot.swift`＋核对 `StoreInventory.swift`（条数、每条旧值指纹、每账户余额）；核对不一致时换回快照并显示“数据升级没有完成”页。
- 阶段 1 做了：账户按分组存多币种行（`Accounts/AccountStore.swift`、`AccountDraft.swift`）；删除币种行／账户只打删除时间；账户页 04（按币种合计、NA、比上次同步只写数字、账户卡片按币种分行）、编辑页 05（类型胶囊、只有银行卡有主币种、添加／左滑删除币种、删除账户）。
- 阶段 1 做了：选账户的地方（手动记账、AI 账户列表、候选确认、余额调整）只用未删除的 SGD 行；账户名显示包含已删除行。
- 阶段 1 测试：新增 `Release30MigrationTests` 7 项（首轮 1 项失败：读版本信息时 SQLite 会把日志并入主文件，改为比较数据后通过）、`Release30AccountTests` 8 项（首轮 1 项失败：测试里手动记账漏填内容，补后通过）。
- 阶段 1 测试：改 `AccountManagementTests`、`FinancialIntegrityLifecycleTests` 用新草稿接口（新增测试辅助 `AccountTestSupport.swift`）；相关 9 个单元套件 47 项、另 17 个迁移／候选／账本套件 177 项通过。编译零警告。
- 阶段 1 测试：UI 测试 `AccountManagementUITests`、`FinancialUITests`、`SpecialFinancialUITests`、`LedgerBatchDeletionUITests`、`TranscriptionUITests` 共 17 项，首轮 16 通过、1 失败（新写的“添加币种”菜单测试：菜单只在点文字时打开，App 改为整行可点；再等键盘出现后输入），补跑通过。
- 阶段 1 验证：模拟器上原有的 2.x 测试库启动时自动升级并生成快照，App 正常打开；编辑页 05 目视与设计稿一致（浅色）。账户页 04 有数据时未目视核对（模拟器输入工具不可靠）。
- 2026-11-19：用户口令“开始阶段 2”，阶段 2 完成，提交 `739ed1f`。
- 阶段 2 做了：所在地偏好 `Settings/LocationSettings.swift`（键 `location.current`，默认新加坡，设置页入口在阶段 4）；新记录默认币种取所在地，并保存币种和所在地。
- 阶段 2 做了：`Accounts/AccountLineResolver.swift`：账户有该币种→用那一行；现金／交通卡／其他收钱→保存时自动加一行；花钱→拒绝并提示先兑换；银行卡没有该币种→暂时拒绝（阶段 3 改为待补充）。
- 阶段 2 做了：余额不能变负 `Finance/BalanceGuard.swift`：新增、修改、删除、批量删除、导出后删除、确认入账、撤销、改初始余额、兑换都先预检；原本已为负的行只拦变得更负；已删除的行不检查；提示用大白话写出账户、币种和变成多少。
- 阶段 2 做了：记账页 02/03：金额右边币种胶囊；支付方式按账户显示；现金没有该币种时支出被拦、保存变灰、可“去兑换”；收入提示“保存后会给 X 加上 Y”；新记录不再有“人民币支付”（旧记录编辑时仍保留）；资金往来去掉“账户间转账”。
- 阶段 2 做了：兑换／转账页 06（`Features/Transactions/TransferView.swift`、`Transactions/ExchangeDraft.swift`）：从／到两张卡片，两端金额手填，同币种默认相等可改，跨币种不复制；入口为账户页“⇄”和记账页“去兑换”；账本里旧的账户间转账点编辑也打开这里；存为原有 internalTransfer，旧记录不改。
- 阶段 2 做了：转账不再要求两端相等（差额即手续费，跨币种金额本来不同）；账本行和交易详情按交易币种显示，非 SGD 行带币种代码；余额调整按币种行记录。
- 阶段 2 过渡状态（阶段 4 统计页重做时改）：账本汇总、分类合计、当天合计、首页“昨天”和每日通知只统计 SGD 记录，其他币种不与 SGD 相加；AI 转录和候选确认仍只用 SGD 行（阶段 5 改）。
- 阶段 2 测试：新增 `Release30EntryTests` 10 项、`Release30TransferTests` 5 项；改旧测试中故意透支的用例（提高初始余额或改为断言被拦）和“转账必须相等”的用例；相关 29 个单元套件 292 项（首轮一次运行 8 项失败，均为上述规则变化导致，改后通过）、另 15 个套件 111 项通过。编译零警告。
- 阶段 2 测试：UI 新增 `Release30EntryUITests` 1 项；`SpecialFinancialUITests` 转账用例改为走兑换／转账页；多处“人民币支付”改为“未指定账户”。11 个 UI 套件 43 项首轮 40 通过、3 失败：一项旧用例从 0 余额银行卡花钱（新规则拦截，改为初始 10.00）、新用例滚动问题、`Stage29AccessibilityUITests` 大字体用例（未改代码补跑通过，判断为偶发），补跑 3 项全部通过。
- 未验证：兑换页、记账页币种的真机目视；兑换页与设计稿 06 的目视对照。
- 下一步：等用户口令开始阶段 3（银行卡外币待补充、实际扣款、外币往来页、待补充竖线）。
- 2026-11-21：用户追加 4 项需求（新增 MYR／TWD 和马来西亚／台湾；CSV 导入为阶段 6；导入页方案；AI“模型只摘、代码来判”并入阶段 5），已回复各项所在阶段和影响；仓库里的 PROPOSAL_3.0.md 尚无 3.13／3.14，待用户补新版或确认以消息和 ADDENDUM 为准。
- 2026-11-21：用户选择按 PROPOSAL 3.10 **清空旧记录**（覆盖阶段 1 “旧记录全部保留”的方案）；随后清空细节和其余问题全部按推荐确认：只清正式交易、保留原文和未确认候选；第一次打开 3.0 必须先选、不能稍后；余额转初始余额；AGENTS 红线到阶段 5 再改；去掉记账页“资金往来”；以用户消息和 ADDENDUM 为准；导入记批次号、不做撤销按钮；导入记录计入统计、不改余额。
- 2026-11-21：阶段 1 补充完成，提交 `3f40bf8`。
- 阶段 1 补充做了：币种表加 MYR（马来西亚令吉）、TWD（新台币），所在地表加马来西亚、台湾；App 代码只改了 `Models/CurrencyTable.swift` 一个文件，验证“只在一处改”成立。
- 阶段 1 补充做了：升级成功后写待清空标记；第一次打开 3.0 显示“开始使用 3.0”页（`Features/Startup/ClearOldRecordsView.swift`），可先导出 CSV，确认两次后清空（`Finance/OldRecordsClearing.swift`）：余额写成初始余额、内存核对不变后一次保存、删除全部正式交易；失败什么都不改、下次仍问。
- 阶段 1 补充做了：记账页只剩支出／收入，编辑已存的余额调整时只显示其用途；UI 测试支持 `-stage30-clear-test`（`DebugSupport/Stage30ClearTestSupport.swift`，只用于独立测试库）。
- 阶段 1 补充测试：新增 `Release30ClearTests` 3 项；`Release30MigrationTests` 新增 1 项（首轮 3 项失败：快照计数把标记文件算进去，改为只数文件夹后通过）；`Release30AccountTests` 表断言改为 5 个；相关 8 个单元套件 67 项通过。UI：新增 `Release30ClearUITests` 1 项，`SpecialFinancialUITests` 资金往来用例改为“新记账没有资金往来＋余额调整”，与 `Release30EntryUITests` 共 5 项一次通过。编译零警告。
- 同步更新：`PLAN_3.0_DATA_MIGRATION.md` 顶部注明清空变更；`PLAN_3.0_IMPLEMENTATION.md` 新增“2026-11-21 追加”（阶段 4／5 调整、新增阶段 6 CSV 导入）。用户放进来的 `PROPOSAL_3.0.md` 修改和 `ADDENDUM_2026-11-21_import_and_currencies.md` 未提交（用户文件）。
- 2026-11-21：用户口令“开始阶段 3”，阶段 3 完成，提交 `d9ee3a4`。
- 阶段 3 做了：核算支持“待补充的一端”：`TransactionFinancials.crossCurrencyAccountID` 标出跨币种一端，金额为空时不进余额；存库用已有的 `crossCurrencySlot`（金额为空＝待补充）和 `crossCurrencyFilledAt`（补齐时间）。
- 阶段 3 做了：银行卡没有该币种时照常保存为待补充（支付方式 `.cardCharge`），卡余额不动；记账页提示“照常保存，这笔会放进「待补充」…”；编辑页 08 金额卡下多“实际扣款”一行（卡主币种，空着显示红色“未补充”，空着也能保存；填了才扣卡；删空退回待补充）；同一页可改原金额和实际扣款（预授权）；换到有该币种的卡变普通交易，换到没有的银行卡仍待补充、扣款币种跟新卡。
- 阶段 3 做了：兑换／转账允许一端留空（不能两端都空），留空一端进待补充；补齐后仍保留标记，从“待补充”移到“最近补充”。
- 阶段 3 做了：外币往来页 07/12（`Features/Foreign/ForeignActivityView.swift`、`Transactions/ForeignActivityReader.swift`）：最近补充｜待补充，有待补充时默认待补充；按银行卡分组、兑换／转账单独一组；最近补充按补齐时间倒序，每次 20 条、滑到底再加载 20 条；点一条打开编辑交易或兑换页。入口：账户页合计卡下一行、银行卡底部“N 笔待补充 ›”、账本汇总卡下一行（首页入口随阶段 4 新首页加）。
- 阶段 3 做了：账本、分类明细里待补充的行左侧 3pt 灰色细竖线（不改文字位置，无障碍读“待补充”）；交易详情显示“未补充”；补实际扣款同样检查余额不能变负。
- 阶段 3 测试：新增 `Release30PendingTests` 7 项（首轮编译错误：测试里 try 位置不对；改后 1 项失败：兑换补齐后从外币往来消失，属实际问题，改为补齐后保留标记，补跑通过）；相关 17 个单元套件 208 项通过。编译零警告。
- 阶段 3 测试：UI 新增 `Release30PendingUITests` 1 项（首轮失败为测试输入焦点问题，三次修正后通过）；10 个 UI 套件 23 项首轮 21 通过，另 1 项 `SummaryUITests` 空范围用例因账本新增“外币往来”一行把“暂无收入”挤出屏幕，改为先下滑再找，补跑通过。
- 未验证：外币往来页、实际扣款行、细竖线与设计稿的目视对照；真机。
- 2026-11-21：用户口令“开始阶段 4”；中途按用户要求暂停，断点提交 `342fa55`；用户口令“请继续”后跑完全量 UI 测试并修完。**阶段 4 完成**，完成提交 `a25cbcc`。
- 阶段 4 已做：设置页最上面“所在地”行（原生菜单 5 项，带“默认 XXX”，选完留在设置页；`Features/Settings/LocationSettingsSection.swift`）；“关于”上方新增“数据”小组，目前只有“导出 CSV”（导入行随阶段 6）。
- 阶段 4 已做：保存原文时记下当时的所在地（`RawEntryRecorder`）；币种表里 MYR 显示名改为“令吉”（设计稿 16），“马来西亚令吉”留作 AI 叫法。
- 阶段 4 已做：首页方案 B（设计稿 01）：标题下“日期 · 📍所在地”只读；输入卡右下角蓝色“保存”小胶囊（原“保存记录”整行按钮和字数去掉）；下面一组三行：昨天 N 笔支出（只写笔数）、外币往来（N 条待补充）、历史记录（N 条待处理，原红色角标去掉）；右下“＋”不变。模拟器目视与设计稿一致（浅色）。
- 阶段 4 已做：汇总按币种和所在地计算（`CurrencySummaries`、`FinancialSummaryEngine.calculateAll`、`FinancialSummaryReader.loadAll`）；账本（统计页）按设计稿 10/14：范围下方“📍 所在地：全部 ▾”和日期范围、汇总卡上下两组（个人支出、个人收入，每币种一行，只列有记录的币种，无记录写“暂无支出／暂无收入”；净收支和笔数去掉）、外币往来一行、分类上方币种按钮（多于一个币种才出现，可横向滑动）、分类明细按所选币种和所在地、日期组标题每币种一行合计、交易行写“币种代码 金额”（支出不带负号，收入“+”绿色）。保留“昨天”段和收入分类（已确认）。
- 阶段 4 已做：昨日报告按币种分别合计，首页“昨天”和每日通知只写笔数（通知“昨天 N 笔支出。轻点查看明细。”）。
- 阶段 4 测试：新增 `Release30SummaryTests` 6 项；改 `DailySpendingReportTests`、通知内容／排程测试、`LedgerRangeTests`、`Stage29IntegrationTests` 的旧断言（首轮编译错误，均为旧的“金额合计”写法，改后通过）；相关 18 个单元套件 150 项通过。编译零警告。
- 阶段 4 测试：UI 测试已按新布局改断言（汇总改为按币种行、去掉净收支和笔数、交易行金额写法、首页“保存”按钮文字、首页昨天行不带金额），新增 `Release30StatsUITests` 1 项；**全量 UI 测试刚开始即按用户要求停止（已跑 4 项全部通过），尚未验证其余**。
- 阶段 4 收尾：全量 UI 测试 63 项首轮 55 通过、8 失败，均为 3.0 新布局引起：每日提醒 3 项（设置页上方多了所在地，入口要先滚动）、首页布局 1 项（断言还是 2.x 历史按钮在输入框上方，改为方案 B）、批量删除 2 项（汇总卡变高，交易行在屏幕下方未加载，改为先滚动再数）、所在地统计 1 项（菜单项文字带“默认 XXX”，改为按开头匹配）、大字号 1 项（见下条）。
- 阶段 4 收尾修了界面：最大字号下候选卡金额改为“SGD 5.80”后把描述挤成窄列（一行 368pt 高、被“确认全部”按钮挡住），现在大字号时金额换到下一行；账本“所在地”按钮和日期范围在大字号时上下排，不再挤成竖条；首页“日期 · 📍所在地”改为一整句文字，大字号时自然换行。
- 阶段 4 收尾测试：上述 8 项补跑全部通过（批量删除选择用例补跑时又偶发一次行数 1≠2，补“滚到看齐为止”后 3 项通过）；全量 UI 未整体重跑，阶段 5 结束时一并全量跑。编译零警告。
- 阶段 4 目视：最大字号首页、账本、候选卡；新建账户（主币种菜单 16、添加币种菜单只列没加过的 17、5 币种加满后“添加币种”行消失 18）与设计稿一致；建好后主币种只读。账户页 0 余额的币种行按规则隐藏。浅色模式；深色未看。
- 2026-11-21：用户口令“开始阶段 5”。代码部分完成：中途提交 `ff9df97`，收尾提交 `362657f`。真实服务商实测和规则文档改动等用户（见下）。
- 阶段 5 做了：AI“模型只摘、代码来判”：模型每笔多输出 `currency`（只能是币种表代码，没说填空）和 `currencyText`（原文里的币种词或符号）；币种由代码定（`Parsing/CandidateCurrencyDecision.swift`）：原文里真有且只指一种币种的词 → 只有一个币种的现金账户 → 原文保存时的所在地默认币种；“¥”“$”或模型说了币种却摘不出原词，用默认值并标待确认；一句话多笔逐笔判断。
- 阶段 5 做了：币种词匹配 `Parsing/CurrencyMentions.swift`，全部读币种表：最长叫法优先（“新台币”“台币”不会认成“新币”，“NT$”“S$”不会认成“$”），英文叫法按整词（“RM”不配“RMB”或英文单词）；提示词里的币种例子和“易混叫法”也由表生成。
- 阶段 5 做了：实时 AI 结果必须带两个币种字段，缺了照旧自动重发一次，仍不行进失败流程，不会悄悄按新币记；不严格输出格式的服务商同样适用。
- 阶段 5 做了：取现、转账、换汇、替人付钱等句子不当收支记，候选标“请到账户页「兑换／转账」手动记”；不再有“人民币支付”和“SGD 等值”那套，新候选直接用原币金额。
- 阶段 5 做了：发给 AI 的账户改为每个账户一条（带它有的币种）；确认入账走手动记账同一套规则（`Transcription/CandidateTransactionBuilder.swift`）：账户有该币种用那一行、银行卡没有进待补充、现金等收钱自动加行、花钱拒绝、余额不能变负；3.0 之前存下的候选照旧按新币规则入账，且只能落在 SGD 行。
- 阶段 5 做了：候选卡片金额带币种（不同币种的组不再相加总额）；候选编辑页有币种选择、账户按账户（不按币种行）选、类型只有支出／收入；改币种会消掉 AI 的币种疑问；原文保存时的所在地随候选组保存。
- 阶段 5 做了：CSV 列只定义一份（`Export/LedgerCSVFormat.swift`，导出和阶段 6 导入共用），共 29 列，新增所在地、账户币种、实际扣款及币种、待补充状态、兑换／转账从／到两端；写了格式说明 `Design/UI-3.0-MultiCurrency/CSV_FORMAT_3.0.md`；“导出后删除”删除前核对文件数据行数和导出条数一致。
- 阶段 5 做了：账本行旧格式金额和“账户支付／账户变动”不再写死 SGD；候选详情页金额按候选币种。版本号改为 3.0（三个 target），更新日志新增 3.0 一条，`ChangelogUITests` 同步。
- 阶段 5 做了：固定测试句子 20 句 `SimpleLedgerTests/Fixtures/ai-eval-3.0.json`（含新台币／新币、令吉、“$”“¥”、一句话多笔不同币种、取现／替人付）；真实服务商测试 `Release30LiveAIEvalTests` 只在提供 Key 时运行，平时自动跳过。
- 阶段 5 测试：新增 `Release30ParsingTests` 14 项（首轮编译错误：测试数据类型写错，改后全部通过）、`LedgerCSVFormatTests` 5 项；全量单元 700 项首轮 23 项失败，均为旧测试的模拟返回缺币种字段、发给 AI 的账户字段多了 currencies、以及 3.0 不再由 AI 记的转账／人民币支付，逐个改为 3.0 写法；`Stage29IntegrationTests` 长流程改为检验“3.0 之前存下的候选”路径。之后 CSV 列变化又让 `LedgerCSVExportTests` 等 3 个套件失败，改后全量单元 706 项通过（实测 AI 1 项跳过）。编译零警告。
- 阶段 5 测试：UI `CandidateApprovalUITests`、`TranscriptionUITests`、`CSVExportUITests`、`ExportDeletionUITests`、`ChangelogUITests`、`Stage29AccessibilityUITests` 共 17 项，首轮 16 通过；更新日志用例因 3.0 条目长、旧版本在更下面，滚动次数不够，加滚动后通过。全量 UI 未跑，留到阶段 6 后一起跑。
- 未做（等用户）：五家服务商真实实测（需要用户的 API Key）和据此在设置里标“不推荐”。
- 2026-11-21：用户同意，在 `PROJECT_PLAN.txt` 末尾追加“十四、3.0 多币种”、`AGENTS.md` 末尾追加“十、3.0 多币种”（只追加，不改旧文；按底稿 `ADDENDUM_3.0.md` 和之后的决定更新为 5 个币种、清空、导入、模型只摘代码来判、29 列 CSV）；红线改为“经用户在 App 内明确确认后可清空一次旧正式交易”；登记 `location.current` 和 `Application Support/MigrationSnapshots/`。提交 `fe816b2`。
- 未验证：真实 AI 准确率；候选编辑页币种选择的目视；真机。
- 2026-11-21：用户口令“先做阶段 6（CSV 导入）”；开工前确认两点：去掉导入页“去账户页建账户 ›”一行；账户名对上但没有该币种时自动给账户加上这个币种（初始余额 0）。阶段 6 完成，提交 `3f2e800`；更新日志补一句另行提交（见本条所在提交）。
- 阶段 6 做了：设置 › 数据 新增“导入 CSV”，导入页按设计稿 19–23（`Features/Import/ImportView.swift`）：选文件 → 读取并核对 → 确认导入 N 条（列出行数、日期范围、按币种的支出／收入合计）→ 完成；确认前不写任何东西。
- 阶段 6 做了：导入只认 3.0 导出格式（`Export/LedgerCSVImporter.swift`，读共用的列定义）；整个文件全导入或全不导入；出错列“第 N 行 + 原因”（界面列前 10 处），账户名对不上时列出全部对不上的名字。
- 阶段 6 做了：导入的记录记同一个批次号（交易新可空栏位 `importBatchID`），只作历史：计入统计，不改任何账户余额，之后修改或删除也不改（统一在 `FinancialLedgerReader.record` 处理）；不进待补充。
- 阶段 6 做了：导入页附一段 AI 转换提示词（`Export/LedgerCSVImportPrompt.swift`，由列定义、币种／所在地表、分类和当前账户名生成），可复制、可展开；`CSV_FORMAT_3.0.md` 补导入一节。
- 阶段 6 测试：新增 `Release30ImportTests` 7 项（首轮编译错误：测试里类型和 try 位置写错，改后一次通过）、`Release30ImportUITests` 2 项一次通过；全量单元 713 项通过（实测 AI 1 项跳过）；全量 UI 65 项一次全部通过（同时覆盖阶段 4、5 以来的全部界面改动）。编译零警告。
- 阶段 6 目视：导入页初始、确认、完成三态与设计稿 19、20、23 一致（浅色）；日期范围较长时换成两行。
- 未验证：真机用“文件”App 选取真实导出文件；失败页与设计稿 21、22 的目视对照；深色。
- 2026-11-22：用户要求 3.0 内部调整三项（手机未装 3.0，不升版本号），完成，提交 `277a8b1`。
- 内部调整做了：账本页去掉“📍 所在地：全部”按钮及页面里的筛选状态，一律显示该时间段全部交易，统计仍按币种分开；日期文字单独一行，与标题、范围按钮左对齐。交易里的所在地、币种字段和汇总引擎的可选所在地参数未动。
- 内部调整做了：设置页“所在地”改为原生菜单选择器（右侧当前值＋上下箭头，原地弹出，选完即生效），选项读所在地表（现有 5 项），菜单项只写地名，说明文字不变。
- 内部调整做了：主页“只保存在本机 · 不调用 AI”右侧加蓝色 ⓘ，点开 sheet“AI 记账说明”（`Features/Home/AIBookkeepingGuideView.swift`）；文字集中在 `Parsing/AIBookkeepingGuide.swift`，照提示词、币种判断、校验、入账代码写，币种／所在地／分类名从表生成；它和提示词、币种判断三处都加了“改 AI 规则时同步更新说明”的注释。
- 内部调整做了：3.0 更新日志改“账本按所在地筛选”一句，新增 AI 记账说明一句。
- 内部调整测试：新增 `Release30GuideTests` 3 项、`Release30GuideUITests` 1 项；`Release30StatsUITests` 去掉账本筛选步骤；单元 `Release30GuideTests`、`Release30SummaryTests`、`ChangelogTests` 11 项通过；UI 首轮 3 项中 `Release30StatsUITests` 失败（原生选择器的当前值不在 value 里，断言改为看 label 或 value），补跑它和 `DailyNotificationUITests`、`SummaryUITests`、`LedgerRangeUITests` 共 11 项通过；`ChangelogUITests`、`Release30GuideUITests` 首轮通过。编译零新增警告。
- 2026-11-22（提交 `7942db6`）：用户同意，`PROJECT_PLAN.txt` 十四.5 删去“可按所在地筛选”，改为注明账本显示全部记录、不按所在地筛选；提交见本条所在提交。
- 内部调整目视：模拟器上主页、说明 sheet、设置页（含展开的菜单）、账本页深浅色各看一遍，正常；账本只看了空数据状态。
- 2026-11-22～23：用户要求 3.0 内部调整两项（不升版本号），完成，提交 `5bd99ef`。
- 内部调整做了：新建／编辑账户选「现金」时名称选填，占位文字“现金”；留空保存为“现金”，已有未删除的同名账户时依次“现金 2”“现金 3”（原来没有重名规则，新加）；其他类型仍必填；名称字段和数据模型不变。
- 内部调整做了：找到 8 处金额输入（记账金额、实际扣款、旧资金往来变化金额、兑换／转账从和到、账户初始余额、余额调整实际余额、候选编辑两种带正负号金额、历史页补填金额），原本都已是系统数字键盘；统一换成 `Features/Shared/AmountTextField.swift`，过滤逻辑在 `Transactions/AmountInputFilter.swift`。
- 内部调整做了：只留数字和一个小数点、最多两位小数；粘贴内容同样整理（去掉币种字样和千分位逗号）；逗号作小数点（含“1.234,56”）能识别；全角数字和句号按半角处理；带正负号的字段保留一个开头符号。存储和计算不变，保存时仍由 `Money.cents` 校验。
- 内部调整修了：兑换页“到”跟随“从”时，若“从”里多打一个点，“到”会误判为手动改过而停止跟随；现在只复制整理后的文字。
- 内部调整做了：3.0 更新日志新增两句（现金名称选填、金额输入统一）。
- 内部调整测试：新增 `Release30InputTests` 7 项（首轮编译错误：测试函数漏写 throws，改后通过）；`Release30AccountTests`、`AccountManagementTests`、`Release30TransferTests`、`ManualTransactionTests` 共 34 项通过。
- 内部调整测试：新增 `Release30InputUITests` 1 项（现金留空两次／填名字、银行卡必填、余额调整、兑换两端、记账金额都弹数字键盘并过滤），首轮几次失败均为测试写法（光标不在末尾、成串输入太快），过程中先后试过在输入时直接整理的两种写法，因界面不刷新或丢键放弃，最后改为逐字输入后通过。
- 内部调整测试：相关 UI 套件 17 项首轮 16 通过；`AccountManagementUITests` 无效输入用例原本输入“1.001”，现在打不进第三位小数，改为输入“1.”（保存时同样被拒），补跑通过；转账跟随修复后补跑 `SpecialFinancialUITests` 转账用例、`Release30InputUITests` 通过。`ChangelogTests`、`ChangelogUITests` 通过。编译零新增警告。
- 内部调整目视：模拟器（独立测试库）新建账户页银行卡／现金占位文字、数字键盘与“完成”、账户列表“现金”“现金 2”、兑换页输入，深浅色各看一遍，正常。
- 未验证：真机；候选编辑页和历史页补填框只经共用组件覆盖，未单独目视；粘贴只有单元测试，未在界面上实测。
- 2026-11-23：用户要求 3.0 内部调整账户编辑页两项（不升版本号、不加更新日志）。第一项完成，提交见本条所在提交（后补：`f8730ec`）；第二项与已定规则冲突，已停下等用户决定（见下条）。
- 内部调整做了：币种行左滑“删除”原为蓝色（全 App 的 `.tint(.blue)` 盖过了系统删除色），现在仍用原生 `swipeActions` ＋ `role: .destructive`，按钮上补 `.tint(.red)` 恢复系统红；行加固定的列表行底色，左滑时那一行保持白色不变灰（按钮后面的浅灰条是 iOS 26 系统自带的滑动区，未改）；排版不动。
- 内部调整测试：新增 `Release30AccountEditorUITests` 1 项（左滑出“删除”、点后该行消失）；`AccountManagementUITests` 5 项；共 6 项一次通过。截图目视（浅色）确认红色和行底色；深色未看。
- 第一项提交 `f8730ec`。第二项与 PROPOSAL 3.3（收钱自动加币种行）、阶段 6 导入规则（导入自动加币种）、“只有银行卡有主币种”冲突，向用户说明后用户选“A：全面限制”；建好后币种能否改用户未答，按推荐与银行卡一致、建好不能改。第二项完成，提交见本条所在提交（后补：`14f8d92`）。
- 内部调整做了：交通卡、其他只能有一个币种，编辑页显示为“主币种”行，从币种表列表选（5 项，与银行卡同一种原生菜单）；隐藏“添加币种”、左滑删除和“至少要有一个币种…”那句说明；脚注改为“交通卡只有这一个币种。建好后不能改…”；已建好的不能改币种。
- 内部调整做了：新建账户（各类型）初始币种改为设置里所在地的默认币种，不再固定 SGD。
- 内部调整做了：从银行卡（留主币种）或现金（留第一行）切到交通卡／其他时，其他币种行保存后的余额（已有行＝记录核算的当前余额，按表单里改过的初始余额折算）都是 0 才自动移除，否则弹“无法切换类型：交通卡只能有一个币种，JPY 还有余额，不能切换。”且什么都不改；余额读不到时同样拒绝。
- 内部调整做了：这两类账户不再自动加币种行：手动记收入、兑换／转账转入、AI 候选入账都拦下（手动记账页提示“X只有 SGD 一个币种，不能记 JPY。请换一个账户，或改币种。”，兑换页新增错误“X只能有一个币种，不能转入 JPY。”），AI 候选新增提示 `CandidateIssueText.singleCurrencyAccount`（追加，不改旧句）；CSV 导入遇到这种行列为错误、整份不导入；现金规则不变。
- 内部调整做了：库里不为交通卡／其他存主币种（`primaryCurrencyCodeRaw` 仍只给银行卡），所以不会出现“待补充”；数据模型不变。账户页这两类账户余额全为 0 时仍显示那一行；候选编辑页脚注和“AI 记账说明”同步改一句。
- 内部调整检查：手机未装 3.0，2.x 每个账户迁移后只有一行 SGD，现有数据里多币种的交通卡／其他为 0 个。
- 内部调整测试：新增 `Release30SingleCurrencyTests` 8 项、`Release30ParsingTests` 1 项、`Release30AccountEditorUITests` 1 项；10 个测试文件的建账户辅助函数因 `setType` 改为可抛错补 `try`。单元 14 个套件 114 项一次通过；UI `Release30AccountEditorUITests`、`AccountManagementUITests`、`Release30EntryUITests`、`Release30InputUITests`、`Release30GuideUITests` 共 10 项一次通过。编译零新增警告。
- 内部调整目视：模拟器（独立测试库）交通卡新建页和主币种菜单截图（浅色），正常；深色、真机未看。
- 2026-11-24 修复了已有账户改成银行卡时主币种对不上的问题（用户要求）：主币种菜单只改未保存行的币种，选账户里没有的币种就另加一行，已保存的行币种和余额不变（`Accounts/AccountDraft.swift`）；提交 `24458f1`。
- 修复测试：`Release30SingleCurrencyTests` 新增 1 项；该套件和 `Release30AccountTests`、`Release30PendingTests` 共 24 项一次通过；零新增警告。UI 和真机未跑。
- 2026-11-27 开屏动画修正（用户要求，3.0 内部修改不升版本）：开工前把工作区未提交的 3.0 设计稿（ADDENDUM 2026-11-21、screens 14–23）在 `2.10-cleanup` 提交备份 `78bf21c`，切回本分支后原样放回为未跟踪文件；核对 2.x 各分支（到 2.12）都是本分支祖先，没有要搬的修复；排查记录提交 `38b79bf`，代码提交 `ad99b4a`。
- 开屏修正原因：数据库原在 App 结构体里同步打开（2.x 首次升级还要快照和两次清点），全在系统启动图期间；开屏建好后首页构建和通知刷新又卡住约 230 ms 才出第一帧；Lottie 前 12 帧空白＋0.25 秒起步，约 330 ms 只有背景。
- 开屏修正做了：数据库改为开屏第一帧显示后再打开（`Finance/StoreLoader.swift`，仍在主线程，因为模型绑定主线程）；后台转录照常在启动时激活，送达结果排队等库打开再保存；进度新增“库已打开”一步并重排权重。
- 开屏修正做了：第一帧后先等约 0.15 秒让第一笔写起来再开始加载；库打开后、发通知前各让出一帧（`Features/Splash/FrameClock.swift`）；写字从第 12 帧开始，`SplashPacer.minimumDuration` 3→2.8 秒，笔画速度不变。
- 开屏修正做了：开屏背景渲染成一张图 `SplashBackground`，开屏和新的 `LaunchScreen.storyboard`（铺满、深浅色同一张，开屏本来就固定深色）共用；`SimpleLedger-Info.plist` 改用 `UILaunchStoryboardName`，去掉 `INFOPLIST_KEY_UILaunchScreen_Generation`；设置页 3.0 更新日志补“优化启动体验：减少启动黑屏，缩短开屏动画前的等待。”。
- 开屏修正计时（模拟器 Release，非首次启动）：开屏建好到第一帧约 230 ms→约 20 ms；背景出现到第一笔约 330 ms→约 0.1 秒（第一帧起就在写）；之后写到第 3 笔左右仍有一次约 0.2 秒停顿（首页构建＋通知刷新，是真实加载）；数据库正常打开约 10–35 ms。
- 开屏修正测试：新增 `Release30LaunchTests` 5 项；改 `SplashPacingTests`（2.8 秒、按帧算速度）；单元 `SplashPacingTests`、`Release30LaunchTests`、`FinancialIntegrationTests`、`ChangelogTests` 共 28 项，UI `SplashUITests`、`StoreUnavailableUITests`、`Release30ClearUITests`、`ChangelogUITests` 共 4 项，均一次通过；App 编译零警告（中途两条隔离警告已改掉）。
- 开屏修正目视：模拟器全新安装时系统启动图即为同一渐变背景（带状态栏），随后无缝接开屏；覆盖安装的那台模拟器仍显示旧的黑色启动图（系统缓存，清 SplashBoard 快照也未立即生效）。真机、首次升级 2.x 库时的计时未验证。
- 2026-11-27 3.0 改为 Beta 版（用户要求手机上和 2.12 同时装）：本分支 App 的 Bundle ID 改为 `com.personal.SimpleLedger.beta`、桌面名称“简记 Beta”（`project.xcproj`），Debug／Release 都是；测试 target 的 ID 不变；版本号仍 3.0。与 `AGENTS.md` 第四节“不改 Bundle Identifier”冲突，按用户本次要求执行，正式版 ID 未动；提交见本条所在提交（后补：`b5d8414`）。
- Beta 的效果：Beta 是另一个 App，数据库、偏好设置、Keychain 里的 API Key、通知、后台转录会话全都独立，装它碰不到 2.12 的数据；Beta 从空账本开始，Key 要重新填，旧账只能用 3.0 导入（2.x 的 CSV 要先借 AI 转格式）；Beta 里不会触发 2.x→3.0 的升级和清空。
- Beta 测试：模拟器上两个 ID 同时装着、各自独立数据目录；`SplashUITests` 1 项、`FinancialIntegrationTests` 14 项一次通过；零警告。手机当时未连接，未装到真机，签名未验证（第一次装时 Xcode 会自动注册新的 App ID）。
- 2026-11-27 用户要求把 3.0 Beta 装到手机：Release 版（提交 `fb4d5fc` 的代码）签名为 `com.personal.SimpleLedger.beta`，安装前后核对手机 App 列表：2.12（`com.personal.SimpleLedger`）仍在、版本不变，新增“简记 Beta” 3.0。Beta 在手机上的功能、开屏和启动图目视由用户自己检查。
- 2026-11-27 3.0 内部修正（用户要求，不升版本）：兑换／转账入口移到记账页、转入方自动添加币种；提交见本条所在提交（后补：`1e1f428`）。
- 开工前向用户说明 4 处冲突／缺漏，用户决定：交通卡／其他仍只能有一个币种（照 11-23 规则拦下，只对现金和银行卡自动加）；记账页选「兑换／转账」时页面原地换成从／到表单；「外币往来」右侧本来就有“N 条待补充”，保持“条”不改；消息里没有第 3 点，更新日志按本次改动补写。
- 内部修正做了：账户页右上角去掉「兑换／转账」(⇆)，只留「＋」；记账页（新记账）类型改为支出｜收入｜兑换／转账三项，选第三项时原地显示从／到卡片、日期、备注，“保存”存为兑换／转账；编辑已有交易时仍只有支出／收入。
- 内部修正做了：兑换页表单拆成 `Features/Transactions/TransferFormSections.swift`，兑换页和记账页共用；编辑已存的兑换、记账页“去兑换”仍打开原兑换页。
- 内部修正做了：兑换／转账保存时，转入方（现金或银行卡）没有所选币种就自动加这一行（初始余额 0，余额＝本次转入），银行卡新行带卡的主币种；去掉“银行卡不能自动添加币种”那条错误；转出方没有该币种仍拦下，提示不变；删除记录不动币种行。
- 内部修正做了：自动加了币种时，回到的页面底部显示约 3 秒的提示“已为 Youtrip 添加 JPY”（新共用组件 `Features/Shared/NoticeToast.swift`；首页、外币往来、交易详情、记账页“去兑换”都接上）；不弹确认框。
- 内部修正做了：记账页说明和“AI 记账说明”里“账户页「兑换／转账」”改为指向记账页；3.0 更新日志“兑换／转账”一句改写（入口在记账页、转入账户自动添加币种）。已存进候选的提示 `CandidateIssueText.recordTransferManually`（“请到账户页「兑换／转账」手动记”）按红线不改，见 ④。
- 内部修正测试：`Release30TransferTests` 新增 4 项（银行卡自动加币种及提示文字、已有币种不提示且交通卡仍拦、转出方没有币种拦下且不加行、删除记录后币种行还在）；与 `Release30SingleCurrencyTests`、`Release30EntryTests`、`Release30PendingTests` 共 34 项一次通过；`ChangelogTests` 2 项通过。
- 内部修正测试：UI `Release30InputUITests`、`SpecialFinancialUITests` 两个转账用例改为从记账页进入；`AccountManagementUITests`、`Release30EntryUITests`、`Release30InputUITests`、`Release30PendingUITests`、`SpecialFinancialUITests` 共 11 项一次通过；新增 UI 用例“转入银行卡自动加 JPY 并显示提示”首轮失败（测试按 id 找到图标和文字两个元素），改按文字查找后补跑通过。App 编译零新增警告；全量未跑。
- 未验证：记账页三项类型、兑换表单和提示条的目视（深浅色、大字号）；真机。
- 2026-11-29～30 3.0 内部补充「按原文自己填」（用户要求，按 `ADDENDUM_2026-11-29_record_manual_entry.md`，不升版本）：提交 `a778a31`。
- 开工前对照代码说明 5 处取舍，用户说明本意（说什么存什么，自己点进去照着填，直接进总表），确认后按此做：三种类型全保留、分类和支付方式照平时记账页的默认值、日期默认原文保存的那一天（账本只记到天）、不加撤销。
- 做了：未转录记录左滑从左到右为「自己填」（灰色铅笔）、「转录」、「删除」；转录失败的记录在「重试」后加「自己填」；底部提示改为“轻点一条看完整原文 · 左滑可自己填、转录或删除／点「选择」可批量处理”。
- 做了：轻点一条未转录记录弹出原文卡片（`Features/History/RawEntryRecordSheet.swift`）：完整原文、AI 转录、按原文自己填、删除这条记录（删除照旧二次确认），× 或下滑关闭；选择模式下轻点仍是勾选。
- 做了：「按原文记账」就是原记账页（`ManualTransactionView` 加 `source`）：标题换成「按原文记账」，顶部只读原文卡片，支出／收入／兑换·转账和全部规则照旧；取消什么都不变。
- 做了：保存时同一次写入里，交易进账本（带原文来源），同时留下和 AI 确认入账一样的完成收据（`Transcription/RawEntryManualPosting.swift`），原文移到「已入账」，不再被「全部转录」处理；原文已被转录或处理时拒绝保存、什么都不写。不改数据模型。
- 做了：「已入账」详情里兑换／转账两端各按自己账户的币种显示金额（`PendingCandidateDetailView`）；3.0 更新日志加一句。
- 测试：新增 `Release30ManualFillTests` 5 项，与 `Release30EntryTests`、`Release30TransferTests`、`Release30PendingTests` 共 30 项一次通过；`ChangelogTests` 2 项通过。App 编译零新增警告。
- 测试：新增 UI `Release30ManualFillUITests` 2 项，首轮 1 项失败（卡片外层的标识盖住了按钮标识，去掉后补跑通过）；`Release30EntryUITests` 1 项、`TranscriptionUITests` 4 项中 3 项通过，`testInterruptedProcessingRecoversLocallyAndWaitsForExplicitRetry` 失败，在未改动的上一提交上同样失败，见 ④。全量未跑。
- 未验证：弹出卡片和按原文记账页的目视（深浅色、大字号）；真机。
- 2026-11-30 修复「未完成转录」提示不弹出（用户要求先查失败测试，不升版本）：提交见本条所在提交。
- 查明：用 `ad99b4a`（开屏修正）前后两个版本对比，前一版通过、这一版起失败；加临时日志看到，重开 App 时“回到前台”那次检查先跑完，提示框弹在“正在检查本机数据…”上，首页换上来时提示框被系统收掉，代码把这当成点了“稍后”，本次运行不再提示。真机上上划关闭后重开，同样会漏掉这个提示（原文不丢，仍可在历史记录里手动重试）。
- 做了：`SimpleLedgerApp.swift` 提示框要等启动步骤全部完成才弹；只有“继续转录”“稍后”两个按钮算用户的回答，被系统收掉不算。临时日志已删。
- 测试：`TranscriptionUITests` 4 项、`SplashUITests` 1 项、`Release30LaunchTests` 与 `SplashPacingTests` 12 项一次通过；修复前该用例在 `ad99b4a` 和 `a778a31` 上都失败。全量未跑。
- 未验证：真机上上划关闭再打开的实际效果；升级时“开始使用 3.0”页之后紧接着弹提示的情况（少见）未单独测。
- 2026-11-30 用户要求在手机上重装 Beta：Release 版（提交 `98d3f87` 的代码，含按原文自己填和未完成转录提示修复）签名为 `com.personal.SimpleLedger.beta`，覆盖安装、未先删除；安装前后核对手机 App 列表：2.12（`com.personal.SimpleLedger`）仍在、版本不变，简记 Beta 仍为 3.0。手机上的功能和 Beta 原有数据是否保留，由用户自己打开检查。
- 2026-12-06 3.0 内部更新「AI 转录提示词 1.0」（用户要求排查转录的所有失败情况、一起完善提示词，13 个问题逐一选择后确认“对，开始”；不升版本）：提交 `3ad5f1e`。回退点标签 `v3.0-before-transcription-prompt-1.0`（`85b916a`）。
- 目标：点了转录就尽量给出一条能确认的记录，不卡住、不失败、不追问；拿不准的字段填最合理的答案并标出来。
- 做了：重写发给 AI 的提示词（`ParsingContract.instructions`，新增 `promptVersion = "1.0"`）：ambiguities 几乎不写；取现／互转／充值／换汇填成兑换／转账（两条账户变化，转入端可写另一币种），替人付钱／朋友还钱／借还填成资金往来；看不出方向时 type 留空；日期总要给；金额说不准留空；表外币种照抄到新字段 `unsupportedCurrencyText`。响应格式加 `toCurrency`、`toCurrencyText`、`unsupportedCurrencyText`。
- 做了：本机整理 AI 返回（`LenientCandidateJSON.cleanRow`）：“5.8元”“S$12”“1,200”这类金额、“2026/11/5”这类日期先整理，读不出的那一项留空，不再让整条转录失败；所有服务商（含 OpenAI）格式不对都重发一次；网络、超时、服务器出错仍不自动重试（用户选）。
- 做了：代码兜底（`ParsingCandidateValidator`）：日期读不出用保存日；方向不明按支出记并提示“收支方向是推测的”；分类缺失或方向不对改为其他／其他收入；多张银行卡没写哪张、AI 给的账户不可用时记为未指定、不提示；“$”“¥”符合所在地币种时直接用、不符才请确认（`CandidateCurrencyDecision`）；原文写了表外币种（如港币、USD）时这条转录失败，提示“币种 App 暂不支持”，原文保留（`ParsingError.unsupportedCurrency`）；余额调整仍提示手动记（新提示句）。
- 做了：AI 兑换／转账候选的确认入账（`CandidateTransactionBuilder.transfer`）与记账页兑换同一套规则：转出方要有该币种，转入的现金或银行卡没有该币种时自动加行，交通卡／其他拦下，只写了一边金额时另一边待补充；资金往来只动一个账户。候选编辑页类型加“兑换／转账”“资金往来”，兑换显示转出／转入账户、转入币种和两边金额；卡片和详情按每条变化的币种显示金额。
- 数据模型（用户 2026-12-06 选“办法二”）：`PendingTransactionCandidate` 加可选栏 `secondCurrencyCodeRaw`（兑换候选的转入币种）；新增 `SchemaV3`，原 `SchemaV2` 冻结成 3.0 Beta 的原样副本，V2→V3 为苹果轻量迁移；`StoreUpgrader` 升级 Beta 库时先快照、前后核对条数、旧值和各账户余额，不一致就换回快照，不触发清空。用 3.0 Beta 原代码（`85b916a`）生成的真实库 `SimpleLedgerTests/Fixtures/v3.0-beta-real.store` 验证。
- 新增候选提示（只追加）：收支方向是推测的、余额调整请到账户页手动记、请补齐转出和转入两个账户、请至少填写转出或转入一边的金额。
- 文档：用户同意后改了 `PROJECT_PLAN.txt` 十四.8（“$”“¥”按所在地、表外币种转录失败、兑换／转账和资金往来由 AI 填、跨币种兑换存两种币种）和十四.14（删去“AI 识别兑换／取现／转账”）；“AI 记账说明”和 3.0 更新日志按新规则改写并加一句提示词 1.0 的说明。
- 文档：用户 2026-12-06 同意后把 `PROJECT_PLAN.txt` 十四.8 里“替人付钱、朋友还钱按一端为空的兑换／转账记”改为“按「资金往来」记”，与实际做法一致。
- 改动文件：`Parsing/`（ParsingContract、LenientCandidateJSON、ParsingCandidateValidator、CandidateCurrencyDecision、AITransactionParser、AIBookkeepingGuide）、`Transcription/`（CandidateReviewValidation、CandidateReviewStore、CandidateTransactionBuilder、CandidateEditDraft、PendingCandidateSafety）、`Models/`（PendingTransactionCandidate、SchemaV2、新 SchemaV3）、`Finance/`（StoreUpgrader、StoreInventory）、`Features/History/` 四个界面文件、`SimpleLedgerApp.swift`、`ChangelogData.swift`。
- 测试：新增 `Release30PromptV1Tests` 17 项（Beta 真实库升级与换回、金额日期整理、单项出错不影响整条、表外币种失败、“$”“¥”按所在地、方向推测、分类兜底、兑换同币种／跨币种加行／待补充、资金往来、提示词与格式字段）。
- 测试：相关 17 组首轮：`Release212Tests` 1 项、`Release30ParsingTests` 2 项按新规则失败（OpenAI 也重发、“$”“¥”按所在地），`Release29ParsingTests` 因提示词句子改动崩溃中断；改测试、把仍有效的旧规则句子留在提示词里后第二轮 `AccountInferenceTests` 2 项按新规则失败（代付改为资金往来、AI 给的不可用账户改为未指定不提示），改后第三轮 182 项全部通过。UI `CandidateApprovalUITests`、`ChangelogUITests` 共 5 项和 `ChangelogTests` 2 项一次通过（跑的是 `3ad5f1e` 的代码）。App 编译零新增警告；全量未跑。
- 未验证：真实 AI 服务商用提示词 1.0 的实际效果（只有模拟响应）；候选编辑页兑换／资金往来的目视；真机上 Beta 库的 V2→V3 升级（装之前请先在 App 里导出一份 CSV）。
- 2026-12-06 用户要求在手机上把 Beta 当正式版装（“原来的版本不要了，数据都不用管，删了就行”）：提交见本条所在提交。
- 做了：本分支 Bundle ID 改回 `com.personal.SimpleLedger`、桌面名称改回“简记”（只改 `project.xcproj` 两项，版本号仍是 3.0）。
- 做了：用户两次确认（正式版的真实账目删除后找不回，选“确定，直接删”；Beta 里的数据带不过来，选“Beta 也一起删”）后，用 Release 版（`683fc1d` 的代码）签名，先删手机上的 2.12（`com.personal.SimpleLedger`）和简记 Beta（`com.personal.SimpleLedger.beta`）连同数据，再装 3.0；装后手机 App 列表只有 `com.personal.SimpleLedger` 3.0。没有备份，旧账目已不在手机上。
- 未验证：新装的 App 能否正常打开、各功能在真机上的表现，由用户自己打开检查。
- 文档：用户同意后把 `AGENTS.md` 第十节第 11 条（Beta 版安排）改为分支已用正式版 ID、手机上只有 3.0。
- 2026-12-08 AI 准确率实测（用户要求的独立任务，只改测试，不改 App 代码、提示词、数据模型和版本号）：测试改动提交 `3b30eb5`；记录本身见本条所在提交。
- 做了：按提示词 1.0 更新 `ai-eval-3.0.json` 标准答案（用户跑前确认）：“¥500”在日本、“$12”在新加坡不再要求待确认；取现改为兑换／转账（DBS −100 → 现金 +100）；替舍友付房租改为资金往来；每句加类型、可接受分类，原文点名账户的加账户。
- 做了：`Release30LiveAIEvalTests` 改为每句跑 3 轮；整句须笔数、类型、金额、币种、无币种待确认、日期为保存日、点名的账户全对才算通过；分类单独统计；记录返回的 token 数。平时无 Key 仍自动跳过。
- 实测：OpenAI `gpt-6.2-sol`（模拟器，用户在本机终端提供 Key）3 轮均 20/20，平均 20/20；3 轮每句结果完全一致；分类 54/54（不判分类的 3 笔都给了“其他”）。
- 实测用量：60 次请求，输入 341,926 token（缓存命中 0），输出 13,909 token。
- 测试：不带 Key 跑一次，自动跳过，编译零警告。全量未跑。
- 未验证：其他四家服务商；真机；评测请求走测试里的普通网络连接，不经过 App 的后台转录通道；20 句都较短，不代表长句和口语化句子的准确率。
- 2026-12-09 修复资金往来丢金额（3.0 收尾第一步，用户选修法 A；不改数据模型、不升版本号）：提交 `eaa9e5a`。
- 做了：提示词升到 1.2，资金往来没说账户时金额仍写在一条 accountID=null 的账户变化里；App 保留这条（卡片显示“账户待选择 -20.00”、橙框），选好账户才能确认；AI 把金额写进实际收支时挪到账户变化；既没账户也没金额仍按未指定。修复了 ④“3.0 资金往来丢金额”。
- 做了：主页 AI 记账说明“资金往来”一条加一句（中英文）。改动文件：`Parsing/ParsingContract.swift`、`Parsing/ParsingCandidateValidator.swift`、`Parsing/AIBookkeepingGuide.swift`、`Localizable.xcstrings`、`Release30PromptV1Tests.swift`。
- 测试：新增 2 项单元测试；`Release30PromptV1Tests`、`Release30ParsingTests`、`Release30GuideTests`、`Release30LocalizationTests`、`Release30PendingTests`、`AccountInferenceTests` 共 68 项，首轮没加 `-testLanguage zh-Hans`（模拟器是英文）有 33 处中文断言失败，加上后全部通过；UI `Release30GuideUITests`、`Release30PendingUITests` 2 项通过。零新增警告。全量未跑。
- 未验证：提示词 1.2 的真实 AI 效果（12-08 的 20/20 是 1.1 的成绩，需用户提供 Key 重测）；之前已存下的这类候选金额本来就没保存，修不回来。
- 文档：用户要求把“给主对话的交接摘要”加为 `AGENTS.md` 第十一节，并在本文件顶部维护该摘要。
- [ ] 其余四家 AI 服务商（DeepSeek、通义千问、Claude、自定义）用 `ai-eval-3.0.json` 真实实测，通过率不够的在设置里标“不推荐”（等用户提供 Key；目前设置里没有“不推荐”标记）。OpenAI `gpt-6.2-sol` 已于 2026-12-08 实测 20/20。
- [ ] 3.0 界面目视核对：记账页三种类型、兑换表单、提示条、原文卡片、按原文记账页、账户页 04 有数据时（深浅色、大字号）；真机（需用户配合）。

### 英文本地化进度

- 范围：用户 2026-12-06 要求新增英文（中文仍为开发语言），分 5 阶段，每阶段完成后停下等用户确认；版本号到最后由用户定。
- 2026-12-06：阶段 1 盘点完成（只读，未改代码），清单见 `Design/Localization/STAGE1_INVENTORY.md`；提交见本条所在提交。
- 盘点结论：约 1,650 处中文字符串；分类、类型、账户类型、币种、所在地在库里都存英文代号，换语言不用改库；候选提示句、转录失败原因等 App 写的中文句子已存进库，建议显示时查对照表翻译；约 354 处 UI 测试按中文文字找元素。
- 2026-12-06：用户对阶段 1 的 6 个问题全选 A（在 3.0 分支做、不升版本；旧 UI 测试固定中文、关键流程和英文测试用标识；金额固定“SGD 1,226.00”；存库提示句照旧存中文、显示时翻译；CSV 列名和取值都跟随语言、导入中英都认；更新日志全部翻译），开始阶段 2。
- 2026-12-06：**阶段 2 中途暂停（用户要求，等口令再继续）**，断点提交 `9446e5c`；暂停时 App 能编译、零新增警告，未跑测试，字符串目录还没生成。
- 阶段 2 已做：工程语言加 en、zh-Hans；新建空的 `Localizable.xcstrings` 和 `InfoPlist.xcstrings`（英文桌面名 SimpleLedger，中文仍是简记）。
- 阶段 2 已做：新增 `Localization/AppText.swift`：`AppText.stored("…")` 存库永远得到中文原句（并进字符串目录），`AppText.display(存的文字)` 显示时换成当前语言、不认识的原样显示；带一个数字的存库句子（“有 N 笔候选内容不完整…”）按模板翻译。
- 阶段 2 已做：分类、账户类型保留 `displayName`（中文，给 CSV／AI 用），新增 `localizedName`（界面用）；币种、所在地表保留中文 `name`，新增 `localizedName`／`CurrencyTable.localizedName(code)`／`LocationTable.localizedName(code)`，表名用 `catalogNames` 进目录；`AppDestination`、`LedgerRange` 加 `title`（rawValue 不变）。
- 阶段 2 已做：候选提示句（`CandidateIssueText`、`CandidateReviewValidation`、`ParsingCandidateValidator`）、`WorkflowRecovery` 两句、旧交易复核说明全部改为 `AppText.stored`，存的值和以前逐字一样；`ParsingError`、`TranscriptionError` 拆成 `errorDescription`（跟随语言）和 `storedMessage`（写进原文失败原因，中文）。
- 阶段 2 已做：显示处接上 `AppText.display`：待确认卡片的疑问、候选编辑页、候选详情、原文失败原因、旧交易复核说明。
- 阶段 2 已做：逻辑文件夹和界面文件里约 370 处没被 Xcode 自动提取的中文改为 `String(localized:)`；用 `+` 拼的句子改成整句插值（批量转录通知、批量确认结果、撤销失败、余额变化、资金往来、原文·时间、创建于、AI 理解等）。
- 阶段 2 有意留到阶段 4：所有日期格式（“M月d日”等）和“今天 ／昨天 HH:mm”、CSV（`LedgerCSV*`）、AI 提示词（`ParsingContract`、`CandidateTitleNormalizer`、`LenientCandidateJSON`、分类 `aiHint`、币种 `aiNames`）。
- 工具：`Design/Localization/sync_catalog.py <DerivedData>`：命令行编译后把提取到的键写进 `Localizable.xcstrings`；`Design/Localization/coverage.py <DerivedData> [summary|all|文件名]`：列出还没被提取的中文。编译用 `-derivedDataPath`，模拟器 iPhone 17；**模拟器系统语言是英文**，单元测试要加 `-testLanguage zh-Hans -testRegion SG`（UI 测试启动参数里已固定中文）。
- 2026-12-06：用户口令“继续”，阶段 2 完成，提交 `ea0c6d9`。
- 阶段 2 续做：脚本跳过的十几行手动改好；“第一笔”中文序数在中文下照旧，其他语言用数字；历史记录分段、状态文字改为跟随语言（rawValue 不变）。
- 阶段 2 续做：界面里的分类、账户类型、币种、所在地名称都改用 `localizedName`；CSV、AI 提示词、导入提示仍用中文名；英文下新建不填名字的现金账户叫 Cash（已有的“现金”账户名是用户数据，不改）。
- 阶段 2 续做：更新日志 84 条、AI 记账说明全部改为可本地化（英文翻译在阶段 3 填）。
- 阶段 2 续做：设置页“所在地”下面新增一行“语言 / Language”（右侧显示当前语言名），轻点打开系统设置里本 App 的页面，不做 App 内切换（`Features/Settings/LanguageSettingsSection.swift`）。
- 阶段 2 续做：补标识：工具栏三个图标 `toolbar-ledger`／`toolbar-accounts`／`toolbar-settings`、首页／记账页／设置页键盘“完成” `keyboardDone`、语言行 `settingsLanguage`；其他关键流程原来就有标识。
- 阶段 2 续做：`sync_catalog.py` 生成 `Localizable.xcstrings`，共 994 个键（英文暂未填）；`coverage.py` 复查，剩下没进目录的中文只有日期格式、CSV、AI 提示词（留到阶段 4）、库里的原始值和 switch 比对用的原句、只在预览里用的标题。
- 测试：新增 `Release30LocalizationTests` 6 项（存库句逐字不变、CSV／AI 用的中文名不变、显示翻译与原样返回、带数字模板、目录里有全部存库句和表名、英文桌面名），一次通过。
- 测试：相关单元测试 29 组共 280 项（加 `-testLanguage zh-Hans`）一次通过；UI `ChangelogUITests`、`OpenAISettingsUITests`、`Release30GuideUITests`、`TranscriptionUITests`、`Release30PendingUITests`、`CandidateApprovalUITests`、`Release30AccountEditorUITests`、`Release30EntryUITests`、`LedgerRangeUITests` 共 18 项一次通过。App 编译零新增警告。全量未跑。
- 未验证：英文下的实际显示（英文翻译阶段 3 才填，目前英文环境下显示中文原句）；语言行的目视（深浅色）；真机。
- 2026-12-06：用户口令“开始阶段 3”；术语表没覆盖的 4 个问题用户全选推荐（页面 Notes，三段 Not Converted／To Review／Recorded；资金往来 Non-Personal；当前余额合计 Total Balance；转录按钮用短版），记在 `Design/Localization/GLOSSARY.md`。
- 阶段 3 已做：`Localizable.xcstrings` 1,007 个键全部填好英文（Apple 风格：标题 Title Case、按钮和正文 Sentence case），只有一个数字的句子按单复数分开写，词序变了的用 `%1$@` 这类编号占位。
- 阶段 3 已做：一词多义拆开：页面标题“账户”用单独的键（Accounts），字段名“账户”是 Account；“备注”译 Note，不和页面名 Notes 撞。
- 阶段 3 已做：英文放不下的地方改用短词（只改英文，中文不变）：账本顶部 Month／Year、记账页顶部 Transfer（读屏仍念 Exchange / Transfer）、账户编辑页小标签 Primary、“默认与金额相同”→ Same as amount；账户类型选项加了“放不下时字号略缩”（minimumScaleFactor），选中变粗不再挤成两行。
- 阶段 3 已做：修了 6 处没接上翻译的文字（设置页“已保存／未配置”、交易详情“未填写”、候选详情“未指定／不适用”、删除确认里的“这一笔”、待发提醒“N 次”、导出页和导入页的“N 笔交易／N 条”）。
- 阶段 3 已做：去掉 6 个页面写死的中文地区设置（`.environment(\.locale, zh_Hans_SG)`，账本、分类明细、导出、兑换／转账、记账、候选编辑），否则这些页面在英文下也显示中文；现在日期选择器跟随系统，中文下不变。
- 阶段 3 目视（英文、模拟器）：首页、账本、记账页、设置、账户（空）、新建账户、历史记录（空）都看过，截断已修；有数据的页面（待确认卡片、交易详情、外币往来等）留到阶段 5 用英文 UI 测试截图检查。
- 仍是中文、按计划阶段 4 处理：所有日期格式（如首页“12月6日 星期日”、账本日期分组）、“今天／昨天 HH:mm”、CSV、AI 提示词。
- 测试（阶段 3）：单元 `Release30LocalizationTests`、`LedgerRangeTests` 共 11 项；UI `LedgerRangeUITests`、`Release30InputUITests`、`Release30AccountEditorUITests`、`Release30EntryUITests`、`OpenAISettingsUITests` 共 8 项；都是中文环境，一次通过。App 编译零新增警告。全量未跑。
- 2026-12-06～07：阶段 3 完成，提交 `9f98833`。
- 未验证：有数据页面的英文显示、深色模式、真机。
- 2026-12-07：用户口令“Yes”，开始阶段 4。
- 阶段 4 已做（日期）：新增 `Localization/AppDateFormat.swift`：中文下照旧用原来的中文格式（画面逐字不变），其他语言按系统语言和地区排日期；始终用新加坡日历和时区。首页日期、账本日期分组、交易详情、待确认、历史记录“今天／昨天 HH:mm”、更新日志日期、每日提醒、余额同步提示都改用它。
- 阶段 4 已做（CSV）：导出的列名和固定取值（类型、用途、分类、所在地、支付方式、待补充、结清状态）跟随 App 语言，英文文件名 `SimpleLedger_起_to_止.csv`；英文取值就是目录里该中文词的英文，界面和文件用同一套翻译。
- 阶段 4 已做（CSV）：导入中英文列名都认，取值逐格中英都认（英文不分大小写）；导入错误提示、导入页 AI 提示词跟随语言（英文版要求英文列名）；存进库的“CSV 导入 第 N 行”照旧中文。
- 阶段 4 已做：AI 出错提示（解析失败、连接测试、钥匙串）在阶段 2 已跟随语言，本阶段复查没有遗漏。
- 阶段 4 已做：新增 61 个键的英文（CSV 列说明、导入错误、“今天／昨天 %@”等），目录共 1,067 个键，全部有英文。
- 测试（阶段 4）：新增 3 项（英文 CSV 导出后能原样导入、手写英文行能导入、英文导入提示词；中文日期格式不变、英文日期模板）；首轮 2 项失败（测试本身写错：导出的列名带引号；英文提示词里的列说明在中文测试环境下是中文，顺带把列说明里的地点名改为跟随语言），改后单元 `LedgerCSVExportTests`、`LedgerCSVFormatTests`、`Release30ImportTests`、`BalanceSyncTests`、`Release30LocalizationTests`、`Release30SummaryTests` 共 60 项通过；测试文件首轮有 1 个新警告，已改掉，零新增警告。
- 测试（阶段 4）：UI `CSVExportUITests`、`ChangelogUITests`、`Release30ImportUITests` 共 6 项（中文环境）一次通过。全量未跑。
- 2026-12-07：日期和 CSV 部分提交 `0581fe6`。
- 2026-12-07：用户确认 AI 提示词改动选 A（三处都改）。
- 阶段 4 已做（AI）：提示词升到 1.1：开头改为“记账候选提取器”，说明原文可能是中文、英文或中英混写，一律同样规则、只用规定代码；App 不是中文时末尾多一段【语言】，要求 summary 用英文、标题／商家／备注保留原文语言；中文用户除开头一句外不变。
- 阶段 4 已做（AI）：币种表各币种加英文叫法（Singapore dollar(s)、yen、yuan、renminbi、ringgit、NT dollar(s)、Taiwan dollar(s)）；单写 dollar、bucks 不加，仍按所在地判断；易混提示没有新增。
- 阶段 4 已做（AI）：AI 记账说明第一节加一条“原文可中英混写；AI 理解按 App 语言写”（含英文）。
- 测试（阶段 4 AI）：新增 2 项（中文下提示词不带【语言】段、英文币种叫法识别）；`Release30PromptV1Tests` 版本号断言改为 1.1；单元提示词／解析／说明相关 12 组 139 项、UI `Release30GuideUITests` 1 项一次通过；零新增警告。全量未跑。
- 2026-12-07：阶段 4 完成，提交见本条所在提交。
- 未验证：真实 AI 对英文和中英混写原文的效果（需用户提供 Key）；英文界面下的日期目视；真机。
- 2026-12-07：阶段 4 提交 `81f0a0a`；用户口令“开始阶段 5”。
- 2026-12-07：**阶段 5 中途暂停（用户要求，等口令再继续）**，断点提交见本条所在提交；暂停时 App 能编译。
- 阶段 5 已做：新增只给测试用的示例数据 `DebugSupport/Stage31LocalizationTestSupport.swift`（启动参数 `-stage31-l10n-sample`，只写进独立的 Stage14 测试库：DBS 银行卡 SGD＋JPY、Wallet 现金、5 笔交易含 1 笔外币刷卡待补充、3 条原文含 1 条“超时”失败），在 `SimpleLedgerApp.swift` 开库时调用。
- 阶段 5 已做：新增英文 UI 测试 `SimpleLedgerUITests/Release30LocalizationUITests.swift`：英文浅色、英文深色、中文深色各走一遍首页、账本、交易详情、账户、外币往来、Notes（转录前后）、记账页、设置（上下），每页存截图附件；英文下检查画面上没有中文（测试转录器写的“Stage22 午饭候选／饮料候选”和设置里“语言 / Language”这一行除外）。
- 阶段 5 已修（测试发现）：几处用中文标点拼接显示文字（交易详情“余额减少 …。”、首页／账户／历史记录的读屏文字、待确认卡片、AI 记账说明里的地点和分类列表），英文下会冒出“，、。”；`AppText` 新增 `comma`／`listComma`／`period`，中文下不变、英文用“, ”“.”。存进库的 AI 备注拼接（`CandidateTransactionBuilder` 的“；”）不动。
- 阶段 5 断点测试：英文浅色那一项前几轮依次发现上面的标点问题和测试本身的导航问题（账本按钮、记账页取消），已改；断点时三项还没完整跑通。
- 2026-12-09：用户口令“继续”，从断点接着做（期间另一个会话在 12-08 做了真实 AI 实测，提交 `3b30eb5`、`e462f15`，与本阶段不冲突）。
- 阶段 5 测试：`Release30LocalizationUITests` 英文浅色、英文深色、中文深色三项一次通过。
- 阶段 5 截图：30 张存到 `Design/Screenshots/Localization/`（en-light／en-dark／zh-dark 各 10 页：首页、账本、交易详情、账户、外币往来、Notes、待确认、记账页、设置上下）；目视英文无截断、无残留中文，中文画面和以前一致。待确认页的“Stage22 午饭候选”是测试转录器写的假数据，不是界面文字。
- 阶段 5 已做：单元测试新增 2 项（目录里每个键都有英文；已存进库的中文句子在英文包里都有翻译）；首轮 1 项失败（目录里有一个 Text("") 产生的空键，测试改为跳过它），改后 `Release30LocalizationTests` 11 项通过。
- 阶段 5 伪语言：新增第 4 项 UI 测试（英文＋双倍长度 `-NSDoubleLocalizedStrings`），一次通过，截图 10 张（pseudo-double-*）。字长翻倍时的风险：首页 Notes 行右侧计数会碰到右下角圆形 + 按钮、账户页余额与“比上次同步”两列被挤到边缘、分段和大标题出现省略号；正常英文长度下都没有，未改布局。
- 阶段 5 全量测试（2026-12-09，模拟器 iPhone 17，`-testLanguage zh-Hans`）：单元 84 组 777 项全部通过；UI 76 项中 75 通过、1 失败（`FinancialUITests` 余额随编辑变化那项：模拟器输入“8.50”只进了“8”，打字丢字，与本地化无关），单独补跑通过。
- 阶段 5 安装：Release 版签名 `com.personal.SimpleLedger`，用 devicectl 覆盖安装到用户 iPhone 17 Pro，未先删除；安装前后手机上都是 3.0（`com.personal.SimpleLedger`）。手机上的数据是否完好、英文显示，由用户打开检查。
- 2026-12-09：阶段 5 完成，提交见本条所在提交。英文本地化 5 个阶段全部完成。
- 未验证：真机上的英文显示和旧数据（需用户打开看）；真实 AI 对英文／中英混写原文的效果；VoiceOver 英文朗读。
- 2026-12-09：阶段 5 提交 `c833650`。
- 2026-12-09：用户确认版本号选 A：不升版本号，英文支持算进 3.0；3.0 更新日志末尾加一条“新增英文界面…”（含英文翻译），目录共 1,069 个键。测试：单元 `ChangelogTests`、`Release30LocalizationTests` 共 13 项、UI `ChangelogUITests` 1 项一次通过。提交见本条所在提交。
- 2026-12-09：用户同意两条规则文档建议：`AGENTS.md` 第五节目录表补 `Localization/` 一行；`PROJECT_PLAN.txt` 一.1 “简体中文界面”改为“简体中文为默认语言，支持英文”。纯文档，未跑测试；提交 `5cfdf92`。

### 演示视频录制工具进度（不升版本、不写更新日志）

- 范围：用户 2026-12-09 要求做自动化英文演示视频（竖屏约 45–60 秒）；分镜表用户已确认；只在调试版加演示启动参数时生效，App 功能和界面不变。
- 已做：演示模式 `DebugSupport/DemoRecordingSupport.swift`（`-stage-demo-recording`＋独立 Stage14 测试库：Cash、DBS Debit（SGD＋JPY）、EZ-Link 和 16 笔近两周英文记录；回放真实 AI 返回，只换账户 ID 和日期）、点击圆点 `DebugSupport/DemoTapIndicator.swift`；接入点 `SimpleLedgerApp.swift`、`AppDelegate.swift`、`RawEntryHistoryView.swift`（均在 `#if DEBUG` 内）。
- 已做：一次性抓取真实 AI 返回 `SimpleLedgerTests/DemoAICaptureTests.swift`＋`scripts/capture_demo_ai.sh`（Key 只在运行时输入，不保存）；演示 UI 测试 `SimpleLedgerUITests/DemoRecordingTests.swift`；配置 `Demo/config/demo_script.json`（字幕、停顿、顺序、片头片尾）；`scripts/record_demo.sh`（一键录制）、`scripts/make_demo_video.py`（ffmpeg 后期）；`.gitignore` 忽略 `Demo/` 下生成的视频等文件。
- 测试：`DemoRecordingTests` 用临时样例 AI 结果（只在临时目录，不进仓库）在 iPhone 18 Pro 模拟器跑 3 次均通过；首轮 112 秒太长（每次查找元素至少 1 秒、逐字输入、圆点动画让测试等待），改后 App 部分约 53 秒。编译零新增警告。
- 提交：`590a37c`。
- 2026-12-09：用户装好 ffmpeg 后开始录制；发现 `Demo/config/ai-capture.json` 不存在（用户的抓取没有成功，原因未知），先用临时样例 AI 结果（不进仓库）把录制和后期跑通。
- 修了：Homebrew 的 ffmpeg 没有画字功能，字幕和片头片尾改为用系统字体画成图片再叠加（`scripts/render_demo_text.swift`）。
- 修了：模拟器录屏偶尔给两帧同一个时间戳，ffmpeg 计时从那里起错乱，字幕与画面最多差约 6 秒；演示模式在屏幕最上方 3pt 显示时间条（`DebugSupport/DemoTimecode.swift`，每秒 10 次），后期按帧读取定位每个镜头、按帧自己做成恒定帧率的副本，最后裁掉时间条。
- 改了：回到首页的过渡片段剪掉（淡入淡出 0.25 秒），字幕放大到画面宽度 4.4%；电池改为满电不充电；片头副标题过长时自动缩小保持一行；GIF 以 1.25 倍速约 15 秒。
- 测试：用样例 AI 结果完整录制 5 次（h264、hevc 各试），最终成片 52.0 秒、3.4MB，GIF 14.8 秒、0.8MB；逐条核对字幕起止画面与镜头一致，片头片尾、封面目视正常。编译零警告。样例结果做的成片已删除。
- 改了：`scripts/capture_demo_ai.sh` 失败时用一句话说明原因（Key 被拒、模型不可用、额度、网络）；用连不通的本机地址试过失败路径，能正确报“网络”。
- 2026-12-09：用户第一次抓取失败（OpenAI 拒绝 Key），换 Key 后抓取成功（openai／gpt-6.2-sol，SGD 5.50、Meals、Cash）；抓取脚本改为清理粘贴带入的空格并显示 Key 首尾和长度（`cecc600`）。
- 正式成片：`scripts/record_demo.sh` 一次跑通，视频 52.1 秒 3.4MB、GIF 14.4 秒 0.8MB；逐条核对字幕起止画面与镜头一致，封面为 AI 结果页、显示真实 AI 理解。`Demo/config/ai-capture.json` 一并提交（只含 AI 回复，不含 Key）。
- 2026-12-09：用户要求高帧率：后期多出一个 `Demo/SimpleLedger_demo_60fps.mp4`（60fps、1080 宽、不限大小，给 YouTube／领英），原 30fps 版（≤10MB）和 GIF 保留；设置在 `demo_script.json` 的 `video.high`。用现有录屏重做：60fps 版 52.1 秒 8.0MB，滚动时 3 秒内 139 个不同画面（30fps 版 76 个），抽帧核对字幕位置正常。
- 2026-12-09：用户确认公开到 GitHub（不加开源许可）：新建公开仓库 `github.com/yanbo-niu/SimpleLedger`，上传 `multi-currency-3.0` 全部历史作为 `main`；上传用 `scripts/publish_github.sh`，在临时副本里把提交邮箱换成 GitHub 隐私邮箱，本地仓库和提交号不变（GitHub 上的提交号与本地不同）。上传前查过全部历史无 API Key。
- 用户把 60fps 版发到 YouTube（不公开，`youtube.com/shorts/0eN0T6LekY4`），README 顶部加上视频链接。
- 新增英文 `README.md`（含 `docs/demo.gif`），功能描述逐条对过代码；片尾卡改为 `github.com/yanbo-niu/SimpleLedger` 并重做后期，片尾画面已目视确认。

### 2.10 整理进度（已完成，保留备查）

- 范围：用户 2026-11-18 授权“彻底整理”：代码整理（A1–A11）、4 项行为改动（B1–B4）、审查、全量测试、逐条核对待办、重写三份文档；数据模型保留到 3.0 再动。
- 提交：摸底 `1003c0f`；批次① `4899a91`、② `c308dd1`、③ `ee0b233`、④ `eb07b8b`、⑤ `ff01d7e`；版本号和审查修复 `df4f505`；进度 `10b7c6c`；之后的测试修复与文档见 ③ v2.10。
- 2026-11-18 用户要求暂停后继续：main 已挪到 2.10；文档修改摘要已向用户汇报。v2.10 整理全部完成。
- 阶段四核对结果（用户逐条决定）：分支合并→测试通过后 main 挪到 2.10；5 条“规则文档同步”→本次写进文档后关闭；v2.9 六句和退款分类实测→并入真机清单；整体真机验收→并入真机清单；v2.8 开屏帧率、v2.7 后台转录真机验证、三家 AI 实测、Icon Composer 目视检查→用户选择删除；UI-01→只留在 ④；UI-02→本次修测试；SPL-01→不修。

### 其他待办（未授权）

- 无。

## ③ 已完成记录（新 → 旧）

### v3.10 — 2026-12-27 — 晚间交通费提醒和首页补记卡片
- 提交：`3de7437`（提醒、设置）、`5d50bf8`（首页卡片、补记页）、`60d3c70`（版本号、更新日志），分支 `release-3.10`。用户要求；不改数据模型。
- 做了：设置新增「交通费提醒」（默认关闭、22:00、可选默认账户）；到点发通知，可直接填金额入账或点“今天没坐车”。
- 做了：没存成功会马上再发提醒说明原因，填过的内容留着；同一次回复只存一笔。
- 做了：首页最下面的卡片提醒最近 3 天漏记的交通费，点开小补记页填写或选“那天没坐车”。
- 做了：早上 8 点提醒改为提前排 45 天。
- 做了：版本号升到 3.10，更新日志加四条（中英文）。
- 测试：第 3 阶段相关单元 98 项、界面 6 项一次通过，正式版编译通过、没有新增警告；前两阶段的测试和首轮失败见 ②「v3.10 进度」。全量未跑。
- 安装：2026-12-27 用户要求，Release 版（`60d3c70` 的代码）用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.8、装后 3.10，账本文件的大小和修改时间装前装后一致。签名仍到 2027-01-02。数据是否完好由用户打开检查。
- 真机检查（用户 2026-12-27 确认）：数据都在；App 关着时填看不懂的内容不入账并发提醒；App 关着时填 3.2 正常入账一笔、余额正确。
- 真机检查（用户 2026-12-27 确认）：锁屏时可直接在通知里填金额入账，不要求解锁。
- 未验证：真机上的“今天没坐车”、首页卡片补记、早上 8 点提醒（用户 2026-12-27 决定不再检查、按通过处理，没有实测）；最小尺寸 iPhone。
- 文档：用户同意后，`AGENTS.md` 第四节登记 `transportReminder.state`；`PROJECT_PLAN.txt` 4.8 改状态行、第九节 45 天、新增第 15～20 条；`README.md` 加一条交通费提醒（`f080bc3`）。
- 发布：2026-12-27 用户要求做完剩余工作，`release-3.10` 快进合并到 main，打标签 `v3.10`，上传 GitHub（`3d607f9..b9c4231`，普通快进）并核对内容与本地一致。

### v3.9 — 2026-12-26 — 账户页「完成」不再挡住初始余额
- 提交：`825a32a`（修复和测试）、`6319644`（版本号、更新日志），分支 `fix-account-keyboard`。用户要求；不改数据模型。
- 做了：修复了新建、编辑账户时键盘上方的「完成」盖住正在填的初始余额；修复经过见 v3.8 的“发布后修复”。
- 做了：版本号升到 3.9，更新日志加一条（中英文）。
- 改动文件：`Features/Accounts/AccountEditorView.swift`、`ChangelogData.swift`、`Localizable.xcstrings`、`project.xcproj`、`Release30InputUITests`、`ChangelogUITests`。
- 测试：账户和更新日志相关 UI 10 项通过（17、17e、18 Pro 分开跑），更新日志和翻译单元 13 项通过；没有新增警告。全量未跑。
- 验收：带此修复的版本（显示 3.8）装到手机后，用户 2026-12-26 告知“数据都在”；没有说明其他检查结果。
- 发布：2026-12-26 用户要求，快进合并到 main，打标签 `v3.9`，上传 GitHub（`4389d87..628cfa3`，普通快进）并核对内容与本地一致。
- 文档：用户同意后，`PROJECT_PLAN.txt` 开头状态行补上 3.9 和已装到手机。纯文档，未跑测试；提交 `08c042c`，用户同意后已上传 GitHub。

### v3.8 — 2026-12-25 — 修改未转录的原文
- 提交：`84087ed`，分支 `release-3.8`。用户要求，先给方案、用户选推荐方案 A；不改数据模型。
- 做了：轻点未转录记录弹出的原文卡片里加「修改」，在同一张卡片里改文字，有取消和保存；空白或没改过时不能保存。
- 做了：只换文字，仍是同一条记录，记录时间和所在地不变；保存后不自动转录；失败的记录改完变回普通未转录，旧错误消失。
- 做了：正在转录时「修改」变灰；保存前再核对一次，已被转录、处理或删除的不保存，打的字留着。
- 做了：改了内容再点取消会先问一句（沿用 3.6 的做法）。
- 做了：「其他 AI」提示词的原文编号后加 4 位文字校验（如 `N3F9A2C-1B4E`）；复制后改过的原文，旧结果跳过并提示重新复制，其他原文照常加入。
- 做了：未转录列表底部提示改为“轻点看全文或修改 · 左滑可自己填、转录或删除”；新文字都有中英文。
- 改动文件：新增 `RawEntries/RawEntryTextEditor.swift`；改 `RawEntryRecordSheet`、`RawEntryHistoryView`、`RawEntry`（只加方法）、`OtherAICSVFormat`、`OtherAIPrompt`、`OtherAIImport`、`OtherAITranscription`、更新日志和版本号。
- 测试：新增 `Release38Tests` 9 项；相关单元 24 个套件 188 项通过。首轮有 10 项失败，都是模拟器用英文跑、测试写死中文，改用中文重跑后通过。
- 测试：新增 `Release38EditNoteUITests` 4 项；相关 UI 6 个套件共 16 项通过，其中英文截图 1 项首轮失败（测试脚本按中文标题找页面），改后通过。
- 测试：小屏 17e 截图看过中文、英文的卡片和修改页，放得下；没有新增警告。全量未跑。
- 未验证：真机；真实 AI 是否照抄变长的编号。
- 文档：用户同意后，`PROJECT_PLAN.txt` 第十四节第 12 条末尾加一句 v3.8 修改原文的规则。纯文档，未跑测试；提交 `4e9ce07`。
- 测试：之后用户要求跑全量。单元 870 项：866 通过、4 跳过（需付费 AI 或手动触发的工具项）。
- 测试：全量 UI 96 项（iPhone 17、17e、18 Pro 同时跑）：95 通过、1 失败。`Release30InputUITests` 在小屏 17e 上单独重跑两遍仍失败，在 17 和 18 Pro 上通过；原因是「完成」按钮盖住初始余额，不是 3.8 引入的，未修，见 ④。
- 发布：2026-12-25 用户要求，`README.md` 加一条修改原文、`PROJECT_PLAN.txt` 状态行（4.7）更新（`e605c00`），`release-3.8` 快进合并到 main，打标签 `v3.8`，上传 GitHub（`9d54741..ea0c7c6`，普通快进）并核对内容与本地一致。
- 发布后修复：提交 `825a32a`，分支 `fix-account-keyboard`，用户要求只改这一处、先不发布，版本号和更新日志未动。
- 修复了小屏新建账户时「完成」盖住初始余额：账户页底部给「完成」留出空间；键盘弹出后金额若仍被盖住，再滚动一次。编辑账户用的是同一页，同样生效。
- 修复测试：新增 `Release30InputUITests` 1 项（四种账户类型、现金第三个币种，金额都不被盖住）；最终代码上账户相关 UI 共 9 项通过，上面失败的那项也在 17e 上通过；没有新增警告。全量未跑。
- 修复过程：前几种写法都没通过测试（交通卡仍被盖住；或页面滚得太晚，紧接着再点会让光标落错位置、余额改错），已换成最终写法。
- 修复未验证：真机。
- 安装：2026-12-26 用户要求，Release 版（`825a32a` 的代码）用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.6、装后 3.8，账本文件的大小和修改时间装前装后一致。重新申请了签名，有效到 2027-01-02。App 内的数据由用户打开检查。

### v3.7 — 2026-12-25 — 「其他 AI」提示词整理
- 提交：`a49f1a2`（测试题）、`37b5742`、`b936557`（提示词和评分）、`f1401cb`（版本号、更新日志），分支 `release-3.7`。用户要求；不改数据模型、CSV 列、粘贴读取、App 内提示词。
- 做了：`Parsing/OtherAIPrompt.swift` 重写：说明全用英文、分段、每条规则只写一处；固定部分 6170→5390 字符。
- 做了：表格每格加引号、按类型给固定行样式、日期必写，修复 Gemini 数错空格子导致日期和标题错列。
- 做了：一条原文写了几个账户时，没写账户的那笔要问；饮料和 BCRS 押金分开写时合成一笔；备注不写打折、优惠券。
- 真实 AI：Gemini（Auto）普通题旧 35/46→新 46/46，追问题 7/8→8/8，分类都是 48/50，标题错位 51/62→0/61；Claude（Opus 5.6 中等，只测新版）46/46、8/8、50/50、0/61。
- 测试：新增 `Release37OtherAIEvalTests`、`Release37OtherAIPromptTests`；相关单元 12 个套件 81 项通过（3.6 的 5 个套件首次漏跑，补跑通过）。
- 测试：`ChangelogUITests` 1 项、`Release31OtherAIUITests` 4 项通过；没有新增警告。
- 测试：之后用户要求跑全量。单元 861 项：857 通过、4 跳过（需付费 AI 或手动触发的工具项）。
- 测试：全量 UI 92 项（iPhone 17、17e、18 Pro 同时跑）：89 通过、3 失败。`FinancialUITests`、`ExportDeletionUITests` 各 1 项单独重跑两遍都通过（偶发）。
- 测试：`SpecialFinancialUITests` 兑换／转账 1 项在小屏 17e 上连续失败：长按不弹“全选”，是测试脚本问题，不是 App 问题；改用删除键清空（`0d9e22f`）后，该套件 4 项在 17e 和 18 Pro 上都通过。
- 发布：2026-12-25 用户要求，`README.md`「其他 AI」一条和 `PROJECT_PLAN.txt` 状态行（4.6）更新（`ab665d0`），`release-3.7` 快进合并到 main，打标签 `v3.7`，上传 GitHub（`a01d05b..a6cd864`，普通快进）并核对内容与本地一致。
- 未验证：真机；ChatGPT；旧提示词在 Claude 上的结果；每版只跑一轮。

### v3.6 — 2026-12-22 — 备份恢复、账本搜索、导入防重复等五项升级；日期按手机时间
- 提交：`76218f4`（日期）、`37bb791`（粘贴）、`f24067a`（导入）、`fdc885d`（搜索）、`c1c45b3`（取消）、`a8774a5`、`0b31694`（备份恢复）、`a15f91e`（测试），分支 `release-3.6`。用户从 v3.5 报告的清单里批准；不改数据模型和存库的值。
- 做了：“今天”“昨天”、AI 的日期基准和每日提醒按手机时间（`Finance/LedgerClock.swift`）；已存记录的日期不变；App 内提示词 1.4→1.5（只改时区）。
- 做了：「其他 AI」粘贴时坏的一行只影响那条原文（整条留在未转录），其余照常加入，并提示第几行、什么原因；修复了④里“一行坏了整段不加入”。
- 做了：CSV 导入默认跳过账本里已有的相同记录（可关），设置 › 导入可整批撤销某次导入；修复了④里“CSV 导入不检查重复”。
- 做了：账本顶部搜索框，按内容、商家、备注、金额查全部日期，最多显示 200 条。
- 做了：手动记账、按原文记账、兑换／转账、编辑候选，填过内容再取消会先问；有未保存内容时不能下滑关闭。账户编辑和余额调整页没有加。
- 做了：设置 › 备份和恢复（`Finance/StoreBackup.swift`、`StoreRestore.swift`、`Features/Backup/BackupView.swift`）：整个数据库、AI 理解、所在地、支付习惯开关存成一个文件，不含 API Key，不加密。
- 做了：恢复前检查文件并显示内容，确认后在下次打开 App 时替换；替换前自动留一份现有数据，核对不一致或中途被中断都会换回。
- 文档：`PROJECT_PLAN.txt` 升到 4.5，`PROJECT_PLAN.txt`／`AGENTS.md` 的日期、备份、导入规则按本版更新（用户同意）；公开文档删去与项目无关的个人用途说明。
- 测试：新增 `Release36Tests` 5 个套件和 `Release36UITests` 5 项。全量单元 857 项：855 通过、2 跳过（需付费 AI）。
- 测试：全量 UI 92 项（iPhone 17、17e、18 Pro 同时跑）：89 通过、3 失败。`PaymentHabitUITests` 因设置页多一行、脚本只会往下滑而失败，改脚本后两台通过；`CSVExportUITests`、`ExportDeletionUITests` 各 1 项因系统保存窗口出得慢失败，单独重跑通过。零新增警告。
- 安装：2026-12-22 用户要求，Release 版（`309cc66` 的代码）覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.4、装后 3.6。签名沿用原描述文件，有效期仍到 2026-12-29，没有延长。数据是否完好由用户打开检查。
- 发布：2026-12-22 用户要求，`README.md` 功能列表补上 3.1～3.6 的新功能（`1210e2f`），`release-3.6` 快进合并到 main，打标签 `v3.6`，上传 GitHub 并核对内容与本地一致。真机清单的逐项结果用户未说明。
- 未验证：真机；真实 AI；真的出国换时区；从真机的「文件」恢复；大账本的备份耗时。

### v3.5 — 2026-12-22 — 全面检查与修复；主页输入提示常驻
- 提交：`c6741a1`、`e03779a`、`86b01e1`、`e9d16a3`、`c1ef725`、`f93c357`、`93d9567`、`a91da8a`（版本号）、`ac93566`（主页）、`dbf872e`（测试），分支 `release-3.5`。用户要求；不改数据模型、CSV 列、存库的值。
- 检查：通读全部 App 代码；扫描全部 Git 历史，没有发现密钥。
- 做了：修复了④里“其他 AI 粘贴把跨币种扣款放进待补充”：提示词写明两个金额各填哪一列，粘贴时读取实际扣款；账户没有那个币种或与消费同币种时不采用，避免记错币种。
- 做了：修复待确认卡片：直接填金额不再覆盖另一币种的实际扣款；直接选账户时币种不同就进待补充（原来确认时被拦下）。
- 做了：修复每日提醒文字每一天都重读全部记录（约 8,800 笔时 1 条 0.19 秒、60 条约 11 秒，按单条推算；修后 60 条共 0.24 秒，模拟器），改为一次读完。
- 做了：修复兑换／转账先填金额再改币种时，“到”留着旧币种的数字。
- 做了：修复编辑已有记录改币种后报币种不同、要重新选账户；现在自动换到同一账户的对应币种。
- 做了：修复支付习惯不认同一账户里第二个及以后的币种。
- 做了：交易详情区分“CSV 导入”“手动记账”“AI 转录”（按原文记账原来误写成 AI 转录）；两句提示去掉过时的“SGD 账户”；补上 2 处漏翻的英文。
- 做了：主页“请写上：消费了什么、金额、币种、付款账户”一直显示，输入时只隐藏例子；列表分隔线两边对齐（用户当天要求）。
- 测试：新增 `Release35Tests` 12 项，修复前 9 项失败（另 2 项是原来就对的行为、1 项测速），修复后全部通过。
- 测试：全量单元 833 项：831 通过、2 跳过（需付费 AI）；首轮误用英文环境有 84 项失败（测试写死中文），改用中文重跑通过。
- 测试：全量 UI 85 项（iPhone 17 和 iPhone Air）：83 通过、2 失败。`SpecialFinancialUITests` 1 项是 v3.3 改了账户页说明而断言没改，改断言后通过；`Stage29AccessibilityUITests` 1 项单独重跑通过（偶发）。
- 测试：主页改动在全量之后，重跑 `SimpleLedgerUITests`、`Release34UITests`、`ChangelogUITests`、`Release30LocalizationUITests`、`Stage29AccessibilityUITests` 通过；修复了④里 `Release31NoteEntriesUITests` 小屏失败（测试脚本滑错方向，不是 App 问题）。零新增警告。
- 未验证：真机；真实 AI 是否按新提示词填两个金额。

### v3.4 — 2026-12-21 — 提示词：说的金额就是要记的金额；主页输入提示
- 提交：`d009ae3`，分支 `release-3.4`。用户要求；不改数据模型、CSV 格式、存库的值。
- 做了：「其他 AI」提示词新增最高优先的“金额照抄”规则（不除、不拆、不扣优惠；“两个人／请客／AA／打折”只是背景；别人还钱用户自己记），附“两个人吃麻辣香锅花了9.3”“现金减5.8”两个例子。
- 做了：「其他 AI」原来的“拿不准就先问”改为只在缺金额、缺账户、或几个数看不出哪个是金额时问，其他（分类、商家、日期、币种）不问；删掉“没写账户就留空、不要问”这条，账户一栏改为“看不出就问我”。
- 做了：「其他 AI」新增“不认识的店名／商品／本地说法先上网查，只在拿不准时查，查完仍不确定就按最可能的填并在备注写明”。
- 做了：「其他 AI」币种一栏写明“我写的币种永远优先，没写才用保存地点的默认币种”，“现在所在地”一行注明只是兜底；App 内的币种判断代码本来就是这个顺序，没改。
- 做了：App 内 AI 转录提示词 1.3→1.4，新增 R7（同样的金额规则和麻辣香锅例子），放在最高优先级一组里；AI 记账说明“金额”一节加一句。
- 做了：主页输入框灰色占位文字由“例如：今天中午吃蛋包饭花了5块8”改为三行“请写上：金额、币种、付款账户／买了什么／在哪买／例如：麻辣香锅 9.3新币 DBS卡”（英文 “Include: amount, currency, account, / what or where / e.g. Mala hotpot 9.3 SGD DBS card”），排版和保存规则不变。
- 做了：版本号 3.4、更新日志 3.4 三条（中英文）、`ChangelogUITests` 版本号 3.4。
- 改动文件：`Parsing/OtherAIPrompt.swift`、`Parsing/ParsingContract.swift`、`Parsing/AIBookkeepingGuide.swift`、`Features/Home/HomeView.swift`、`Features/Settings/ChangelogData.swift`、`Localizable.xcstrings`、`project.xcproj`。
- 测试：新增 `Release34Tests` 5 项，连同 `Release31Tests`、`Release32Tests`、`Release30PromptV1Tests`、`Release30GuideTests` 共 63 项通过；首轮 `Release30PromptV1Tests` 1 项因漏改“提示词 1.3”失败，`Release32Tests` 1 项因模拟器是英文失败，改后用中文参数重跑通过。
- 测试：新增 `Release34UITests` 2 项（中、英文占位文字，iPhone 17e 截图确认完整显示、保存按钮仍需输入后才可点）通过；`SimpleLedgerUITests` 13 项中首轮 1 项因占位文字断言（换行读成空格）失败，改断言后通过；`ChangelogUITests` 首轮因多了一版要多滑几下才到 2.0 而失败，改滑动次数后通过。零新增警告。全量未跑。
- 未验证：真机；真实 AI 是否照做（上网查要看所用 AI 是否开了联网）。
- 安装：2026-12-22 用户要求，Release 版（`e05fb4f` 的代码）用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.3、装后 3.4。首次构建因本机没有可用的签名描述文件失败，用同一 Team 自动重新生成后成功，签名有效到 2026-12-29。数据是否完好由用户打开检查。

### v3.3 — 2026-12-18 — 中文界面审查与修正
- 提交：`1497789`（第一批：跨币种记账页、走不通的地方）、`f15304f`（第二批：文字放不下、措辞、版本号），分支 `release-3.3`。用户要求（先审查后按推荐全部修改）；不改数据模型，不改存库的值，英文原文不改。
- 审查：iPhone 17e 深色、浅色两遍截图约 290 张，1,111 条中文逐条读过；问题按走不通／放不下／措辞列表，用户回复“按推荐开始”。
- 做了：手动记账和按原文记账，选了没有这个币种的账户时，新建也直接显示“实际扣款”框，可当场填，也可空着进待补充；跨币种时不再显示“默认与金额相同”和“单独填写账户变化”，预览按账户币种显示扣款，空着时写“实际扣款未填，保存后放进「待补充」”，下方说明同步改写。
- 做了：账户里没有这个币种的错误提示加上“或把这笔的币种改成该账户的币种”（替人付钱、朋友还钱时的出路）；资金往来本身的规则不变。
- 做了：「外币往来」两个标签没有记录时显示说明；CSV 导入遇到一端没填的兑换／转账，提示怎么改。
- 做了：放不下的文字：首页输入框最小高度 260→200，小屏保存后“历史记录 N 条待处理”不再被“＋”挡住；编辑候选“实际个人收支（SGD）”不截断；待确认底部提示改成一行“轻点修改 · 右滑确认 · 左滑编辑或删除”；转录结果改成“2 条已转录，待确认；1 条失败。尚未入账。”（0 的不显示）；候选的原文时间显示“今天 12:08”（精确时间留给读屏）；账户页、已入账空页说明改短。
- 做了：措辞：“批准”统一为“确认入账”，“原始记录”统一为“原文”，“账户未知”统一为“未指定账户”，“每日通知／每日收支提醒”统一为“每日提醒”，错误提示里“非个人收付”改为“资金往来”，“付款方式”改为“支付方式”，“还差：名称”改为“还差：内容”（只改显示，存的原句不变）。
- 做了：交通卡、“其他”账户编辑页写“币种”不写“主币种”，不显示主币种标签；“其他只有这一个币种”改为“‘其他’类账户只有这一个币种”，CSV 导入同类提示写出账户的币种；账户编辑页去掉“作废”“一直在”“不弹确认”等口语。
- 做了：CSV 导出“文件说明”改为按各自币种输出；交易详情“支付方式”写账户名（原来写“账户支付”）；设置首页模型没保存时显示“未保存”（原来“未配置”，但 AI 页已预选默认模型）；金额没填时不再先显示金额错误；“实际个人支出（原金额）”改为“（消费币种）”；AI 记账说明“拿不准”改为“不确定”。
- 做了：所有改过的中文句子在字符串目录里补上英文（沿用原英文，新句子新写），删掉被替换的旧条目；版本号 3.3、更新日志 3.3 三条（中英文）、`ChangelogUITests` 版本号 3.3。
- 改动文件：`Features/Transactions/ManualEntrySections.swift`、`Features/Foreign/ForeignActivityView.swift`、`Features/Home/HomeView.swift`、`Features/History/`（`CandidateEditorView`、`PendingCandidateDetailView`、`PendingReviewController`、`RawEntryHistoryView+Bars`）、`Features/Accounts/`（`AccountEditorView`、`AccountsView`）、`Features/Ledger/CSVExportView.swift`、`Features/Settings/`（`SettingsView`、`ChangelogData`）、`Features/Notifications/DailyNotificationSettingsView.swift`、`Transactions/`（`ManualTransactionSaver`、`TransactionDetailReader`、`LedgerBatchDeletion`）、`Transcription/`（`RawEntryTranscriber`、`CandidateReviewStore`、`CandidateReviewValidation`）、`RawEntries/`（`RawEntryHistory`、`RawEntryBatchDeletion`）、`Export/LedgerCSVImporter.swift`、`Parsing/AIBookkeepingGuide.swift`、`Localizable.xcstrings`、`project.xcproj`。
- 测试：新增 `Release33UITests` 1 项（新建手动记账当场填实际扣款，不进待补充，余额按扣款减少），第一批和最后各跑一次，都通过。
- 测试：单元测试 `Release32Tests`、`Release30ImportTests`、`Stage24TranscriptionRecoveryTests`、`Release30SingleCurrencyTests`、`FinancialIntegrationTests`、`RawEntryHistoryTests`、`Release30PendingTests` 共 63 项通过；第一次在英文模拟器上跑，2 项因写死中文失败，加中文参数后通过。
- 测试：UI 测试 `CandidateApprovalUITests` 4、`ChangelogUITests` 1、`Release30AccountEditorUITests` 2、`Release30EntryUITests` 1、`Release30LocalizationUITests` 4（含英文无中文检查）、`Release30ManualFillUITests` 2、`Release30PendingUITests` 1、`Release32CrossCurrencyUITests` 1、`Release33UITests` 1、`TranscriptionUITests` 4 共 21 项通过；`Release31NoteEntriesUITests` 1 项仍失败，同 ④。按新文字改了 6 个测试文件的断言。零新增警告。全量未跑。
- 截图复查：改动后用临时截图脚本（不提交）重拍记账页、首页、待确认、外币往来、账户编辑、CSV 导出、编辑候选、交易详情，确认改动生效；脚本在设置页最后一步点不中“所在地”停下，设置页的“未保存”没有截到。
- 未验证：真机；标准尺寸 iPhone 17 未单独截图；英文界面只靠英文 UI 测试检查没有中文，没有逐页看排版。
- 安装：2026-12-18 用户要求，Release 版（`7763714` 的代码）签名 `com.personal.SimpleLedger`，用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.2、装后 3.3。数据是否完好由用户打开检查。
- 没做（按用户决定）：「」和“”引号统一；资金往来跨币种的完整处理（只改了提示）。存库的旧提示句（如“请到账户页「兑换／转账」手动记”）没改。

### v3.2 — 2026-12-17 — 跨币种付款：用一种币种消费、从另一种币种的账户付
- 提交：`2b8325f`，分支 `release-3.2`。用户要求（报告的 bug：“其他”账户付外币消费无法记账）；不改数据模型。
- 做了：编辑候选选了没有这个币种的账户（银行卡、交通卡、“其他”）时，账户变化自动换成账户自己的币种，标题写成“账户 1 变化（CNY）”，“与实际收支同额”隐藏；空着确认后进「待补充」。换回有这个币种的账户就恢复同额。
- 做了：交通卡和“其他”账户不再拦外币收支，按它唯一的币种扣（和银行卡的实际扣款同一套，记在交易的跨币种那一端）；首页“+”和按原文记账也一样，显示“实际扣款”。现金账户规则不变（没有这个币种不能花）。
- 做了：AI 提示词 1.2→1.3：原文同时写了消费金额和账户实际扣款时，账户那一条照抄扣款金额，toCurrency/toCurrencyText 写账户的币种；代码判断后直接填好两个金额。只写了外币金额时，账户扣款标“待补充”，不再出“交通卡和‘其他’账户只有一个币种”的提醒。银行卡外币消费也改成这种写法，确认后同样进待补充（结果和以前一样）；v3.2 之前存下的候选照旧走原来的路径。
- 做了：存储：候选已有的 `secondCurrencyCodeRaw`（原来只给兑换／转账的转入端用）在“个人收支 + 一条账户变化”时表示账户变化的币种；读回检查放宽到这种情况。不改库结构。
- 做了：旧候选上的“所选账户里没有这个币种”“只有一个币种”两句提醒，在编辑候选改成账户币种并保存后自动去掉。
- 做了：「外币往来」分组标题和记账页实际扣款行，对交通卡／其他写“微信 · CNY”，不写“主币种”。AI 记账说明（ⓘ）「外币刷卡与待补充」改写 2 条、加 1 条；编辑候选账户变化下的说明改写。以上都有英文。
- 做了：版本号改 3.2（三个 target 的 `MARKETING_VERSION`）；更新日志加 3.2 三条（中英文）；`ChangelogUITests` 版本号改 3.2。
- 改动文件：`Accounts/AccountLineResolver.swift`、`Transactions/ManualTransactionDraft+Accounts.swift`、`Transcription/CandidateEditDraft.swift`、`CandidateReviewValidation.swift`、`CandidateReviewStore.swift`、`CandidateTransactionBuilder.swift`、`Parsing/ParsingCandidateValidator.swift`、`ParsingContract.swift`、`AIBookkeepingGuide.swift`、`Models/PendingTransactionCandidate.swift`（只改读回检查和注释）、`Features/History/CandidateEditorView.swift`、`PendingReviewController.swift`、`Features/Transactions/ManualEntrySections.swift`、`Transactions/ForeignActivityReader.swift`、`Localizable.xcstrings`、`ChangelogData.swift`、`project.xcproj`。
- 测试：新增 `Release32Tests` 11 项（含用户给的验收句子：-8.00 SGD 正餐、微信 -41.33 CNY、无提醒、确认后微信按人民币减少），连同相关旧套件 `Release30PromptV1Tests`、`Release31Tests`、`Release30PendingTests`、`Release30SingleCurrencyTests`、`Release30EntryTests`、`Release30ParsingTests`、`ParsingCandidateTests`、`PendingBatchApprovalTests`、`Release30GuideTests`、`Release30LocalizationTests` 共 139 项通过（中文模拟器）。
- 测试：首轮测试代码 1 处编译错误；首轮在英文模拟器上跑，几个套件因写死中文失败，改用中文后全部通过；`Release30ParsingTests` 一项原来断言交通卡会被拦，按新规则改了断言；两处断言提示词版本 1.2 改成 1.3。
- 测试：新增 UI 测试 `Release32CrossCurrencyUITests` 1 项（真实编辑候选页面：“其他”人民币账户、同额开关消失、标题 CNY、确认后人民币余额正确），首轮因测试里输入初始余额的方式不对失败，改测试后通过；`CandidateApprovalUITests` 4 项、`Release30PendingUITests`、`Release30EntryUITests`、`ChangelogUITests` 各 1 项通过。第一次跑 UI 测试时模拟器“加载辅助功能超时”，一项没跑，重启模拟器后重跑。
- 测试：`Release31NoteEntriesUITests` 1 项失败（选分类那一步找不到按钮）；在未改动的 v3.1 代码上同样失败，不是本次引起的，见 ④。零新增警告。全量未跑。
- 未验证：真机；真实 AI 是否按提示词 1.3 摘出两个金额（只用模拟响应测了本地处理）。没改：「其他 AI」粘贴（另一套 CSV 格式）仍只在兑换／转账里读 to_currency，外币消费粘贴回来时账户扣款进待补充。
- 规则文档：与 `PROJECT_PLAN.txt` 第十四节冲突，按本次要求做：第 3 条“交通卡和‘其他’只能有一个币种”仍成立，但不再拦外币收支；第 4 条“外币刷银行卡先进待补充”扩展到交通卡和“其他”；第 8 条提示词新增“账户那边的币种”。建议改写这三条，等用户同意。
- 文档：用户同意后 `PROJECT_PLAN.txt` 升到 4.5：第十四节第 3 条注明单币种账户不再拦外币收支，第 4 条“待补充”扩展到交通卡和“其他”（现金不在此列），第 8 条补提示词 1.3 摘账户那侧币种和金额；开头状态行加 3.2。纯文档，未跑测试。提交 `abb5d84`。
- 安装：2026-12-17 用户要求，Release 版（`abb5d84` 的代码）签名 `com.personal.SimpleLedger`，用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.1、装后 3.2。数据是否完好由用户打开检查。

### v3.1 — 2026-12-12 — 「其他 AI」转录、一条原文记多笔
- 提交：阶段 1 `03ea6bf`、阶段 2 `6632b90`、阶段 3 `ab7b051`、阶段 4 `96ae327`；设计稿 `4d8334d`；AGENTS 登记 `5787d91`。分支 `release-3.1`。用户要求；不改数据模型。
- 做了：历史记录「其他 AI」按钮复制英文提示词，30 分钟内回到 App 自动读剪贴板里的 CSV 进「待确认」；设置 › 导入加「从剪贴板粘贴」；按原文记账一次记多笔。细节见 ②「v3.1 进度」。
- 文档：用户同意后 `PROJECT_PLAN.txt` 升到 4.4：更新开头状态行，第十四节第 10 条补充「其他 AI」粘贴进待确认、确认后才入账。之后用户同意，第 12 条补充按原文记账一次记多笔。
- 做了：版本号改 3.1（三个 target 的 `MARKETING_VERSION`）；更新日志加 3.1 三条（中英文）；`ChangelogUITests` 版本号改 3.1。
- 测试：`ChangelogTests` 2 项、`ChangelogUITests` 1 项通过；各阶段测试见 ② v3.1 进度。全量未跑。
- 验收：用户 2026-12-13 告知真机验证通过（清单 5 项：覆盖安装数据保留、其他 AI 往返、错误剪贴板只提示、设置里粘贴、按原文记两笔含英文界面），未逐项说明结果；清单从 ② 删除。
- 发布：2026-12-13 用户要求，main 快进到 release-3.1 的发布提交 `fd18662` 并打附注标签 `v3.1`。
- GitHub：2026-12-13 用 `PUBLISH_BRANCH=main scripts/publish_github.sh` 上传，GitHub `main` 普通快进（`1c0580d..6fb5c63`，不是强推）；用 GitHub 接口建附注标签 `v3.1`，指向 `6fb5c63`（即本地 `fd18662`）；之后又上传了本条记录。上传前查过新增改动里没有 API Key。
- 安装：2026-12-14 用户要求，Release 版（`89aa4ba` 的代码）签名 `com.personal.SimpleLedger`，用 devicectl 覆盖安装到 iPhone 17 Pro，未先删除；安装前手机显示 3.0、装后 3.1。数据是否完好由用户打开检查。


### v3.0 — 2026-11-19～12-09 — 多币种与英文界面
- 提交：发布提交 `193ddea`（main 快进到这里、打附注标签 `v3.0`）；开发过程和各次提交见 ②「v3.0 进度」「英文本地化进度」。
- GitHub：2026-12-09 用 `scripts/publish_github.sh` 上传，GitHub `main` 普通快进（`6325090..8d2c56a`，不是强推），之后又上传了本条记录；脚本不推标签；用户同意后用 GitHub 接口在 GitHub 上建了附注标签 `v3.0`，指向发布提交在 GitHub 上的对应提交 `8d2c56a`。
- 验收：用户 2026-12-09 告知按 3.0 真机清单（10 项，装在 iPhone 上覆盖安装）验收通过，未逐项说明结果；清单从 ② 删除。
- 测试：2026-12-09 全量（模拟器 iPhone 17，`-testLanguage zh-Hans`）：单元 84 组 777 项全部通过；UI 76 项中 75 通过、1 失败（`FinancialUITests` 余额随编辑变化那项：模拟器打字丢字），单独补跑通过。
- 测试：② 里的待办“3.0 验收前跑一次全量单元测试和 UI 测试”按上面的结果于 2026-12-09 勾掉（用户要求）。
- 未覆盖：这次全量在资金往来修复（`eaa9e5a`）之前；该修复只跑了相关单元 68 项和 UI 2 项。

### v2.12 — 2026-11-19 — AI 服务商与模型可切换，新增通义千问和自定义
- 提交：`b2f30db`。用户要求（口头称“2.1”，按 PROGRESS 当前 2.11 取下一个版本 2.12）；不改数据模型、ModelContainer、存储位置和 Bundle ID。
- 做了：新建“服务商表”（`Settings/AIProvider.swift` 顶部注释标记处），每家一行：名称、请求格式、Base URL／地域、默认模型、预设模型、是否严格 JSON Schema、Key 存放名、额外参数；以后加服务商只加一行。
- 做了：DeepSeek、通义千问、自定义共用同一套 Chat Completions 请求代码（`json_object` 模式＋同一份提示词）；OpenAI 仍走 Responses API（严格 JSON Schema、effort low），Claude 仍走原生 Messages API，二者行为不变。
- 做了：新增通义千问（百炼，OpenAI 兼容），地域可选新加坡／中国北京／中国香港，用官方仍支持的共享域名，只需 Key、不需要业务空间 ID；默认 qwen-plus；请求带 `enable_thinking: false` 关闭思考。
- 做了：新增“自定义（OpenAI 兼容）”：自己填 Base URL（只接受 https，自动去掉末尾的 /chat/completions）、模型名（允许“/”）、API Key。
- 做了：每家都可从预设模型选择或选“自定义模型名”手填；各服务商的模型、Key 分开保存，切换互不影响；旧设置的存储键全部不变，无需迁移（v2.11 列表外的旧模型如 gpt-5.4-mini 显示为自定义模型名）。
- 做了：预设模型按官方文档核对（2026-11-19）：DeepSeek deepseek-flash、deepseek-v4-pro；Claude claude-opus-5-5、claude-sonnet-5-5、claude-haiku-5-5、claude-fable-5-2；千问 qwen-plus、qwen-flash、qwen3.8-flash、qwen3.8-max；OpenAI 沿用 v2.11 列表。
- 做了：OpenAI 以外的服务商返回的 JSON 未通过本地校验（格式或字段类型不对）时自动重发一次，仍失败走原失败流程、原文保留；HTTP 错误不重发；App 被系统唤醒补送的结果不重发。
- 做了：测试连接支持千问和自定义（发一个 1 token 的 ping）；新增中文错误：千问 401 提示“Key 无效或与所选地域不匹配”、自定义未填 Base URL、千问欠费归为额度不足、模型不支持关闭思考归为“所选模型不支持当前请求参数”。
- 新增本机偏好键（非机密）：`ai.qwen.region`、`ai.custom.baseURL`、`ai.model.qwen`、`ai.model.custom`；新增 Keychain 服务名 `com.personal.SimpleLedger.qwen`、`com.personal.SimpleLedger.custom`。
- 版本：三个 target 的 `MARKETING_VERSION` 2.11 → 2.12；更新日志新增 2.12；`ChangelogUITests` 版本号改为 2.12。
- 改动文件：`Settings/AIProvider.swift`、`Settings/AISettings.swift`、`Settings/AIConnectionTester.swift`、`Parsing/AITransactionParser.swift`、`Parsing/ParsingContract.swift`、`Transcription/RawEntryTranscriber.swift`、`Features/Settings/SettingsView.swift`、`Features/Settings/ChangelogData.swift`、`project.xcproj`；测试新增 `Release212Tests.swift`，改 `Release211Tests.swift`（列表外旧模型改为“自定义模型名”、DeepSeek／Claude 现在也有列表）、`Release27BackgroundTranscriptionTests.swift`（端点改为按设置计算）、`ChangelogUITests.swift`。
- 测试：首轮测试编译错误 2 次（测试辅助类的主线程隔离、旧测试的函数引用写法），修正后 10 个相关单元套件 115 项中 113 项通过；`Release212Tests` 2 项失败是测试样例 JSON 写错（支付方式值不存在），修正后该套件 14 项补跑通过。`OpenAISettingsUITests` 3 项、`ChangelogUITests` 1 项、`ChangelogTests` 2 项通过。编译零警告。全量未跑。
- 未验证：真实千问／DeepSeek／自定义服务的接口（全部是模拟响应）、千问三个地域是否都开通了预设模型、设置页千问和自定义布局的目视检查、真机。

### v2.11 — 2026-11-18 — OpenAI 模型改为列表选择，默认 gpt-6.2-sol
- 提交：`af55a3a`。用户要求；不改数据模型，模型仍存原键 `openai.supportedModelID`。
- 核对：调用走 Responses API（`/v1/responses`），原默认模型是 `gpt-5.4-mini`（不是 gpt-5.4）；按 OpenAI 官方模型页和推理文档，gpt-6.2-sol／astra 不接受 effort “none”，最低是 low；不涉及 temperature。
- 做了：OpenAI 默认模型改为 `gpt-6.2-sol`；设置页 OpenAI 的模型输入框改为下拉列表（gpt-6.2-sol（默认）、gpt-6.2-astra、gpt-6.1-terra、gpt-5.4），不标价格（用户要求）；DeepSeek、Claude 仍为输入框。
- 做了：已保存模型升级后不变；不在列表里的旧模型（如 gpt-5.4-mini）作为额外一项保留在列表末尾。
- 做了：OpenAI 请求加 `reasoning.effort = low`；`max_output_tokens` 仍为 16000。
- 做了：服务商以 400 拒绝参数时显示“所选模型不支持当前请求参数，请在设置中换一个模型；原文未改动。”
- 版本：三个 target 的 `MARKETING_VERSION` 2.10 → 2.11；更新日志新增 2.11；`ChangelogUITests` 版本号改为 2.11。
- 改动文件：`Settings/AIProvider.swift`、`Settings/AISettings.swift`、`Parsing/ParsingContract.swift`、`Parsing/AITransactionParser.swift`、`Features/Settings/SettingsView.swift`、`Features/Settings/ChangelogData.swift`、`project.xcproj`；测试新增 `Release211Tests.swift`，改 `OpenAISettingsTests.swift`（默认模型断言）、`OpenAISettingsUITests.swift`（改用下拉列表选模型）、`ChangelogUITests.swift`。
- 测试：首轮新测试文件编译错误（默认参数的主线程隔离），修正后 8 个单元套件 99 项通过（含 `Release211Tests` 5 项）；`OpenAISettingsUITests` 3 项、`ChangelogUITests` 1 项通过。编译零警告。全量未跑。
- 未验证：真实 OpenAI 是否接受四个模型和 effort low（尤其 gpt-5.4，官方文档未查到其支持值）、真机。

### v2.10 — 2026-11-18 — 代码整理、审查与文档重写
- 提交：`1003c0f`（摸底清单）、`4899a91`、`c308dd1`、`ee0b233`、`eb07b8b`、`ff01d7e`、`df4f505`、`10b7c6c`，测试修复与文档见本版本最后一次提交。用户授权“彻底整理”；不改数据模型（用户选择留到 3.0）。
- 做了（不改行为）：消掉 7 条编译警告，恢复零警告；过时注释改为现状；测试专用代码集中到 `DebugSupport/`；拆分名不副实的文件，界面文件里的计算移到逻辑文件夹；`OpenAI*` 类名改为 `AI*`（存储键不变）；三份金额解析合一；交易转核算输入和两种批量删除的重复代码合并；候选状态字符串集中到 `Models/CandidateStoredValues.swift`；历史记录页 989 行拆成 4 个文件。
- 做了（用户确认的行为改动）：界面金额统一 `SGD 1,226.00`；撤销统一 10 秒；“昨天”在首页／通知／昨日页统一只说支出，通知标题改“昨日支出”；数据库打不开时显示“无法打开本机数据”页面而非闪退。
- 审查修复：通知设置页说明文字同步为“支出笔数和合计”；离开前台申请的后台宽限时间补上到期处理，避免系统收回时结束 App。
- 文档：`AGENTS.md` 重写（工作方式、数据红线、新增代码结构与命名规范）；`PROJECT_PLAN.txt` 升为 Version 4.1，按实际代码更新服务商、收入分类、CSV 列、通知、历史记录页、撤销、后台转录和 v2.9 解析规则，阶段路线图压缩为完成清单；本文件 ①② 重写、待办按用户逐条决定处理。
- 版本：三个 target 的 `MARKETING_VERSION` 2.9 → 2.10；更新日志新增 2.10；`ChangelogUITests` 版本号改为 2.10。
- 测试：全部单元 621 项通过（新增 `Release210Tests` 5 项）。全量 UI 58 项首轮 54 通过、4 失败：账户负余额和汇总净额 2 项是测试仍断言旧金额写法，改断言后补跑通过；转账 1 项“无法全选原值”是已知模拟器键盘偶发，补跑通过；UI-02 设置页 1 项见下条。新增 `StoreUnavailableUITests` 1 项通过。
- 修复了 UI-02：设置页 API Key 测试在返回动画未结束时点击、且只按元素判断焦点；改为等动画结束、等键盘出现后输入（只改测试）。手动在模拟器复现确认 App 本身重新进入后能正常弹出键盘。修复后该类 3 项连续两轮全部通过。
- 未验证：真机（见 ② 真机验证清单）。

> 版本号格式“大版本.小版本”。1.0–1.9 是 2026-11-11 按提交历史补定的（此前 Marketing Version 一直是 1.0），日期取每组最后一次提交日。

### v2.9 — 2026-11-18 — AI 解析：金额按实付、减少补充确认
- 提交：`18e0fa9`。用户要求；不改数据模型、ModelContainer、存库提示原句和批准逻辑。
- 根因：提示词没说“X减Y＝从账户 X 付出 Y”，却有“明确余额调整只提取增减差额”，“现金减5.8”易被当成余额调整或减价；退款／返现／押金规则篇幅大且无“没说就别推断”；后处理在性质、分类、原文片段对不上时各追加一条补充提示。
- 做了：提示词开头加 R1–R7 最高优先级规则（金额即实付实收、不推断优惠、X减Y／X加Y 的含义、只有明确词才用返现／退款／退押金分类、没提账户不算歧义、分类等次要信息直接给唯一答案），附 6 个对应示例。
- 做了：余额调整限定为明确说“调整／校正／对账／余额改为”；退款段和收入段注明仅原文明确提到时适用；三个退款类分类的 AI 说明加“仅原文明确说…时使用”，“其他收入”说明去掉“平台返现”。
- 做了：后处理里 AI 漏填分类（未填，而非方向填错）的普通支出／收入自动记为“其他”／“其他收入”，不再提示（用户选 5A）；原文片段不逐字对应时仍用完整原文作依据，但不再追加“请对照原文核对”（用户选 5A）。
- 未改：朋友还钱仍是资金往来 actual=0（用户选 1B）；没提账户仍按习惯推断或未指定，不新建默认账户（2A）；仍需点一次“确认入账”（3A）；人民币缺 SGD、转账缺一方、个人／代付分不清仍会询问（4A）。
- 更新日志新增 2.9；三个 target 的 `MARKETING_VERSION` 2.8 → 2.9；`ChangelogUITests` 写死的版本改为 2.9。
- 改动文件：`Parsing/ParsingContract.swift`、`Parsing/ParsingCandidateValidator.swift`、`Models/TransactionTypes.swift`（仅 aiHint 文字）、`Features/Settings/ChangelogData.swift`、`project.xcproj`；测试新增 `Release29ParsingTests.swift`，改 `ParsingCandidateTests.swift` 两处旧断言、`ChangelogUITests.swift`。
- 测试：新增 `Release29ParsingTests` 11 项（提示词规则与示例、退款分类说明、6 个验收句的模拟响应均一次完成且通过最终入账校验、漏填分类兜底、方向填错仍提示、片段改写不提示、金额不明只问金额）。
- 测试：首轮新测试文件编译错误（辅助函数类型），修正后相关 12 个单元套件 113 项中 111 项通过；`ParsingCandidateTests` 1 项失败，是断言旧规则“漏填分类须核对”，按 5A 改断言后该套件 23 项补跑通过。`Release25Tests`（BCRS、押金退回）全部通过；`ChangelogUITests` 1 项通过。全量未跑。
- 未验证：真实 AI 是否遵守新规则（模拟响应只证明提示词内容和本地处理）、真机。

### v2.8 — 2026-11-17 — 新的开屏动画
- 提交：`90e0fb2`。用户要求；不改数据模型、ModelContainer 和业务逻辑。
- 做了：冷启动先显示开屏页，黑底加蓝紫光晕，「简记」两个字由 Lottie（lottie-spm 4.6.1）一笔一笔写出，线条为白→浅蓝→淡紫渐变，外加蓝色发光。
- 做了：写字进度跟随真实启动步骤（数据检查、余额同步、通知刷新、未完成转录检查）；CADisplayLink 逐帧推进，最快 3 秒写完，不超前于加载、不回退，等待时只有外圈发光缓慢呼吸。
- 做了：加载完成后轻点立即进首页（不用等写完），未完成时点击无效；写完停在最后一帧，无提示文字，切换无动画。
- 做了：未完成转录提示改为进入首页后再弹；数据检查失败时开屏让位给原来的重试页。
- 做了：系统启动屏改为黑色（避免白屏闪一下）；Info.plist 打开 120Hz（`CADisableMinimumFrameDurationOnPhone`）。
- 改动文件：新增 `Features/Splash/`（`SplashView.swift`、`WritingAnimationView.swift`、`StartupProgress.swift`、`jianji_writing.json`）、`SimpleLedger-Info.plist`、`Assets.xcassets/LaunchBackground.colorset`；修改 `SimpleLedgerApp.swift`、`Finance/FinancialStartupView.swift`、`Features/Settings/ChangelogData.swift`、`project.xcproj`（版本号、Lottie 包、Info.plist）。
- 测试：16 个 UI 测试文件启动参数加 `-skip-splash`（仅 DEBUG 有效）；`ChangelogUITests` 中写死的“2.6”（2.7 时已过期）改为 2.8。
- 测试：新增 `SplashPacingTests` 7 项、`ChangelogTests` 2 项通过；`SplashUITests` 1 项、`SummaryUITests` 4 项通过；`ChangelogUITests` 首轮因写死 2.6 失败，改后重跑通过。全量未跑。
- 未验证：真机、ProMotion 120Hz 实际帧率、从通知冷启动。

### v2.7 — 2026-11-16 — 转录切后台／锁屏不中断，批量转录后台完成
- 提交：`8a4fe56`。用户要求；不改数据模型，无迁移。
- 原因：历史记录页在 App 离开前台（含下拉控制中心）或离开该页时会主动停止转录，并把记录标成“转录失败：解析已取消”，不是系统打断。
- 做了：去掉离开前台／离开页面时的停止转录；转录改由全 App 共用的一个转录器执行，离开页面后继续。
- 做了：所有 AI 转录请求（单条和批量）都交给系统后台通道（background URLSession），请求体先写入受保护的临时文件，完成即删除；同时最多 3 个连接，其余由系统排队。
- 做了：选中的记录一次性全部提交；结果仍只保存为待确认候选，不直接入账。
- 做了：App 被系统结束后由系统唤醒送达结果时，只在原文仍在等待同一次转录凭据时保存；重复送达、旧请求结果一律忽略，不会产生重复候选。
- 做了：转录进行中禁止自动锁屏，结束／停止后恢复；切后台时申请宽限时间，用于保存刚返回的结果，不再发起新请求。
- 做了：全部完成且 App 不在前台时发一条本地通知（共 X 条，Y 条待确认，Z 条未成功）；首次转录时按系统规范询问一次通知权限，拒绝不影响转录。
- 做了：上划关闭 App 后，下次打开时把残留“处理中”恢复为可重新转录，标为“转录未完成”而不是“转录失败”，并弹窗“有 X 条记录未完成转录”，可选“继续转录”或“稍后”。启动和回到前台时先向系统确认仍在运行的请求，避免误判。
- 做了：App 重启后若系统仍在处理，历史记录显示“正在后台转录 X/Y”。
- 改动文件：新增 `Transcription/BackgroundTranscriptionSession.swift`、`Transcription/TranscriptionBatchProgress.swift`；改 `RawEntryTranscriber.swift`、`OpenAITransactionParser.swift`（拆出响应解析与错误归类，逻辑不变）、`RawEntryHistoryView.swift`、`RawEntryHistory.swift`、`SimpleLedgerApp.swift`、`DailyNotificationRuntime.swift`、`ChangelogData.swift`、`project.xcproj`（2.6 → 2.7）。
- 测试：新增 `Release27BackgroundTranscriptionTests` 8 项（24 条同时提交并各保存一次、默认仍逐条、重复送达只存一组、旧凭据结果忽略、系统取消→未完成并提示继续、App 被杀后恢复再继续、真实错误原因保留、任务标记读写）；与转录相关的 12 个单元套件共 107 项首轮全部通过。
- 测试：`RawEntryHistoryTests` 与新套件补跑 12 项通过。UI：新增 `testTranscriptionContinuesAfterLeavingTheAppAndReturning`（转录中按 Home 6 秒后回来，结果正常进入待确认）通过；`TranscriptionUITests` 中断恢复用例首轮失败（无障碍状态仍读“转录失败”），改为“转录未完成”后补跑通过；`TranscriptionUITests`、`CandidateApprovalUITests`、`Stage29AccessibilityUITests` 其余 8 项首轮通过。全量未跑。
- 未验证：真机后台行为（模拟器单元／UI 测试用的是模拟解析，不经过系统后台通道）、真实 API、锁屏、后台时间耗尽、20 条以上真实批量、完成通知送达。

### v2.6 — 2026-11-16 — 界面文案专业化
- 提交：`bc0b0a7`。用户要求；只改显示文字，不改数据模型、业务逻辑、AI 提示词和 CSV。
- 做了：按用户确认的清单 `Design/文案修改清单-v2.6.md`（全部按默认建议）统一术语并润色约 150 处文案：待确认、确认入账、交易、原文、账本、账户间转账、内容、商家／地点、SGD、API Key、钥匙串、核对、昨天、轻点／轻扫，弹窗按钮“知道了”改“好”。
- 做了：通知文案去掉口语和催促语气（标题“昨天的账”改“昨日收支”）；错误提示统一为“发生了什么＋怎么做”。
- 做了：历史记录分栏“待批准”显示为“待确认”：给 `RawEntryHistoryFilter` 加显示用 `title`，枚举原始值不变（清单 D1 方案 A，未存库）。
- 做了：移除 API Key 确认框里的按钮改为“移除”（清单原写“移除 API Key”，与页面上同名按钮重名导致 UI 测试无法区分，标题已写明对象）。
- 未改（清单第三节，涉及存库或逐字比对）：候选待补充提示 16 句、`WorkflowRecovery` 两句、交易“待复核”原因 4 句、“共 N 笔”、分类显示名、CSV 列名和内容。
- 更新日志：新增 2.6；历史条目只润色措辞，2.3 的“待批准”保留原名并注明 2.6 起称“待确认”。三个 target 的 `MARKETING_VERSION` 2.5 → 2.6。
- 改动文件：`SimpleLedger/` 下 37 个 Swift 文件（只改字符串，另 `RawEntryHistory.swift` 加 `title`）、`project.xcproj`；测试同步 21 个文件的中文断言。
- 测试：相关 11 个单元套件 149 项，首轮 2 项失败（测试里两处旧文案漏改），修正后补跑 2 套件 15 项通过。
- 测试：按钮和标题改名影响几乎所有 UI 测试，跑了全部 UI 测试 55 项，首轮 8 项失败：6 项是测试旧文案漏改，修正后补跑通过；`SpecialFinancialUITests` 转账 1 项“无法全选原值”属已知键盘偶发，补跑通过。
- 测试：`OpenAISettingsUITests.testMissingCredentialsDiscardedDraftAndOfflineConnection` 在 iPhone 18 Pro、iPhone 17 上连续 3 次键盘焦点失败；用 v2.5 提交 `672dec7` 原代码同样失败，不是本次引起，未修（记入 ④ UI-02）。
- 未验证：真机、VoiceOver 朗读效果、大字号下新文案换行。

### v2.5 — 2026-11-14 — 新增三个退款类收入分类、CSV 精简
- 提交：`aac9a44`。用户要求；不改数据模型，无迁移（分类按文字代号保存，新增代号不改库结构）。
- 新增收入分类：押金退款（`depositRefund`，含 BCRS、租房、物品、共享单车等各种押金）、银行卡返现（`cardCashback`）、其他退款（`otherRefund`），排在“奖学金/补助”后、“其他收入”前；按普通收入计，到账账户同额增加。
- 分类集中在 `Models/TransactionTypes.swift`：代号、显示顺序、中文名、新增的 `aiHint`（给 AI 的一句说明）都在此处，提示词里的收入分类清单改为从这里生成。
- AI 提示词：BCRS 退押金改归 depositRefund，并说明押金退款“包括但不限于 BCRS”；退款／返现分别归 otherRefund／cardCashback；发给 AI 的分类列表附 meaning 和收支方向。
- 旧记录不动（用户选 A）：已记在“其他收入”的退押金、退款不会自动改分类。
- CSV：去掉交易ID、账户1/2 ID、来源原文ID 和“复核状态”（用户选 A）；“类型”改为支出／收入／资金往来，另加“资金往来用途”和“币种”（SGD）；支付方式直接写账户名，转账写“账户间转账”；时间改为 `2026-11-14 12:30`；共 17 列。
- 导出后删除仍用内存里的导出 ID 快照，不读 CSV 列，不受影响；App 无 CSV 导入。
- 更新日志新增 2.5；三个 target 的 `MARKETING_VERSION` 2.4 → 2.5。
- 改动文件：`Models/TransactionTypes.swift`、`Parsing/ParsingContract.swift`、`Export/LedgerCSVExporter.swift`、`Features/Settings/ChangelogData.swift`、`project.xcproj`；测试新增 `Release25Tests.swift`，改 `LedgerCSVExportTests`、`Stage29IntegrationTests`、`SimpleLedgerTests`（分类清单）的预期。
- 测试：新增 `Release25Tests` 8 项（BCRS 退押金与租房押金退回的模拟 AI→确认→余额／统计／CSV、返现＋退款拆两笔、手动录入与编辑、提示词、分类清单）全部通过。
- 测试：相关 10 个套件 94 项，92 项通过；`AccountInferenceTests` 2 项失败，原因是 v2.3 起非法账户／人民币带账户改为“纠正并提示”而不再整组拒绝，这 2 项旧断言未同步（`Release23ParsingTests` 断言新行为并通过）；不是本次改动引起，未修改。
- 测试：相关 UI 5 项（手动录入收入、编辑删除、CSV 导出 3 项）首轮全部通过。全量未跑。
- 旧 BCRS bug：v2.3 的修复只改了提示词，本次用模拟响应证明 BCRS 收入候选能校验、确认、入账、统计和导出；真实 AI 是否把 type 和分类填对仍未验证。
- 未验证：真机、真实 AI 分类准确率、Excel／WPS／Numbers 打开新 CSV。
- 修复了：`AccountInferenceTests` 2 项过时断言（用户要求），改名为 `…AreClearedAndFlagged`、`…IsFlaggedNotKeptAsRMB`，改为验证 v2.3 起的“清空错误账户／人民币带账户改为提示核对”，只改测试不改 App；该套件 13 项通过。
- 规则文档：用户要求删除 `AGENTS.md` 中“每阶段约 5–10 分钟、超过先拆分”一条，已删除；`PROJECT_PLAN.txt` 第十二节第 3 条仍有同样内容，未改。

### v2.4 — 2026-11-13 — 2.3 代码审查、冗余清理与修复
- 提交：`9654be4`。用户要求的 2.3 审查；不改数据模型，无迁移。
- 审查范围：2.3 提交 `e1df7d8` 的全部代码改动及相邻模块（账本汇总、交易详情／编辑、候选批准／撤销、解析校验、通知图标配置）；上次全量测试（v2.0，`a8a4acd`）之后只有 2.3 改过代码。
- 修复了：待批准里 0 笔的记录点“无需入账”后仍弹出“撤销”，点了会报“无法撤销”错误；现在只有真正入账了交易才提供撤销。
- 修复了：10 条 Swift 并发编译警告（2.3 新增 5 条，2.0／2.2 及更早遗留 5 条），改为闭包调用、可选默认参数，并给 `AccountMovement`／`TransactionFinancials`／`PaymentMethod` 三个纯数据类型加 `nonisolated`；运行行为不变，干净构建除苹果 App Intents 工具提示外零警告。
- 删除：无引用的 `DestinationPlaceholderView.swift`（Stage 01–03 占位页）、未使用的 `AppStyle.cardInsets`、空的 `AppIcon.appiconset`（工程图标早已指向 `Icon_SimpleLedger`）。
- 更新日志：新增 2.4；2.2 条目改为准确的“OpenAI、DeepSeek 和 Claude”三家。
- 新增测试 `Release24ReviewTests` 4 项：分类明细合计与账本分类汇总一致（含新加坡月界、未批准排除、收支分开）、编辑／删除后两处同步、0 笔确认不提供撤销、撤销后账户余额精确恢复。
- 测试：相关单元 19 个套件 184 项，首轮 2 项新测试因测试代码复用保存器失败，修正测试后通过；相关 UI 6 个类 15 项首轮全部通过。
- 测试：加 `nonisolated` 后干净构建，财务核心／迁移／旧 schema 升级／CSV／候选批准等 17 个套件 163 项通过。全量未跑。
- 排版：iPhone 17e 深色模式下分类明细页和待批准卡片截图检查，无截断、重叠；大字号沿用 Stage29 最大字号 UI 测试（本次通过）。
- 未验证：真机、真实 AI、通知送达与点击、iPhone SE（模拟器只有 iOS 27.2，最小用 iPhone 17e 代替）。

### v2.3 — 2026-11-13 — 分类明细、历史记录重做、新图标
- 提交：`e1df7d8`。用户要求三项一起做；不改数据模型，无迁移。
- 开发前发现该工作区分支是从 main（1.11）建的，经确认无改动后重置到 `ui-redesign-2.0` 的 `4acc8b0` 再开发。
- 分类明细页：账本分类行可点击，进入 `CategoryDetailView`（合计、笔数、按日分组列表，点行进交易详情）；账本与明细共用 `FinancialSummaryEngine.categoryKey`。
- 分类明细：编辑／删除后该分类没交易就自动返回；切到空范围显示“记一笔 X 支出”（“未分类”不显示）。
- 历史记录顶部只剩“未转录／待批准”；“已入账”移到右上“…”→“查看已入账”。
- 未转录：一行原文、左滑转录／删除、底部“全部转录（N）”、失败卡片红字＋重试。
- 待批准：一条原文一张卡片，右下“确认”一键确认（去掉确认弹窗），右滑确认、左滑编辑／删除，底部“确认全部可确认的 N 条”。
- 缺项卡片橙色描边，就地补折合金额／账户／AI 疑问；补齐前确认按钮灰色。
- 新增撤销：确认后 120 秒内、交易未被改过才可撤销（`undoApproval`），整体一次保存或整体拒绝。
- 待批准“删除”＝标为“已处理，无需入账”（`completeWithoutPosting`）。
- 解析卡住修复：AI 前后矛盾不再让整条失败，能确定的直接纠正、其余清空并提示；字段提醒按当前值实时计算，补齐即消失。
- 提示词补充：字段一致性、多张卡依据不足时留空、BCRS 押金并入消费（退押金记“其他收入”）、收入分类与到账账户。
- 新图标：`Icon_SimpleLedger.icon` 换为气泡＋硬币两层，背景改为 Icon Composer 底色（浅 #FFFFFF→#E4E8EE，深 #2E2E33→#08080A）；`actool` 确认生成三种外观。
- 测试：相关单元 136 项通过（7 项旧断言按新规则改写）；相关 UI 21 项，首轮 3 项失败，修正后通过。全量未跑。
- 未验证：真机、真实 AI 对银行卡／BCRS／收入的识别、新图标在主屏／通知的显示、深色／着色观感。

### v2.2 — 2026-11-13 — AI 解析支持多家服务商
- 提交：`f92240d`。实施中用户把范围收窄为 OpenAI、DeepSeek、Claude；Base URL 固定，只能改模型名。
- 新增 `AIProvider.swift`（服务商、默认模型、端点、各自 Keychain 与偏好键、模型名格式校验，拒绝 `sk-` 开头）。
- 默认模型：OpenAI `gpt-5.4-mini`（Responses API）；DeepSeek `deepseek-flash`；Claude `claude-opus-5-5`（`anthropic-version: 2026-10-21`）。
- 旧安装没保存过服务商一律视为 OpenAI，沿用原 Keychain 条目和偏好键，升级不用重填 Key。
- DeepSeek／Claude 不依赖严格 schema，新增 `LenientCandidateJSON.swift` 宽容解析；OpenAI 仍走原严格路径；本地财务校验不变。
- 业务规则变更（用户同意）：原文片段对不上时不再整组失败，改为保留候选并提示“请对照原文核对”。
- 错误提示新增“余额或额度不足”“模型名不存在”；Claude／DeepSeek 超时放宽到 180 秒。
- 测试连接：OpenAI／Claude 查模型信息（免费）；DeepSeek 发 `max_tokens: 1`（会产生极少费用）。
- 设置页：服务商 Picker、模型名输入、“恢复默认模型”，并提示文本会发给所选服务商。
- 测试：14 个相关单元套件 137 项通过；Key 输入框焦点问题当时未解决，后在 v2.0 合并时修复（见 v2.0）。
- 未验证：真机、三家真实 Key 调用、DeepSeek JSON 模式稳定性、Claude 是否在 180 秒内返回、真实错误文案能否命中关键词。

### v2.1 — 2026-11-13 — 账本“昨天”、默认今天、隐藏空分类
- 提交：并入 `312a40a`（与 UI 2.0 第 6 步同一次提交）。不改数据模型。
- 账本分段改为“昨天／今天／本月／今年／自定义”；“昨天”与首页、每日通知共用 `FinancialSummaryCalendar.previousDay`。
- 账本每次进入默认“今天”；首页“昨天”行直达账本的“昨天”（新增 `.yesterdayLedger`）。
- 分类列表只显示有记录的分类，整块为空时显示“暂无支出／暂无收入”。
- 测试：单元 19 项通过；相关 UI 通过；`SummaryUITests` 两项旧假设经用户同意只改测试后通过。

### v2.0 — 2026-11-12～13 — UI 改版 2.0（用户明确的大版本）
- 提交：设计稿 `3145bc0`，第 1–9 步 `62bdda3`、`daf5e2c`、`ccc0db9`、`b6d1858`、`312a40a`、`937d6b3`、`247db64`、`ff11e31`；文档 `a8a4acd`、`4acc8b0`。
- 授权：一次完成 `UI_SPEC.md` 第 6 节全部 9 步（不受“一次一阶段”限制）；新建分支 `ui-redesign-2.0`，在 main `781457b` 打标签 `v1.11`。
- 用户选定的默认决定：待确认多组依次展开、账本分段同时筛选列表、余额调整改为“填实际余额”、候选不显示“AI 推断账户”标签（需改模型）、保留“昨日记录与支出”页。
- 第 1 步：全局蓝色 tint，共用组件 `Features/Shared/GlassComponents.swift`。
- 第 2 步：首页玻璃工具栏、历史胶囊带角标、输入卡片、新增“昨天”一行、右下“+”。
- 第 3 步：历史记录卡片化，左滑转录／删除，正圆选择圈与底部悬浮栏。
- 第 4–5 步：待确认分区内直接审核（`PendingReviewController`），批量批准／左滑批准都走原 `prepareApproval`＋幂等 `approve`。
- 第 6 步：账本顶部胶囊、范围分段、汇总卡片、按日分组、只读交易详情页；原独立“收支汇总”页删除并入账本。
- 第 7 步：手动记账表单（支出／收入／资金往来分段、大号金额、支付方式胶囊）。
- 第 8 步：账户余额合计卡；余额调整改为“填实际余额”（`BalanceAdjustmentView`，差额＝实际−当前，保存前复核）。
- 第 9 步：导出 CSV 改弹出页，设置分组，更新日志改版本卡片，`MARKETING_VERSION` → 2.0。
- 同分支合入 v2.1、v2.2（用户同意）；v2.2 的 Key 输入框焦点问题在此修复（两个焦点状态合并为一个）。
- 测试：全量单元 569 项通过；全量 UI 55 项首轮 48 通过，修正后在 `a8a4acd` 上重跑 55/55 通过（约 65 分钟）。
- 未验证：真机。

### v1.11 — 2026-11-12 — 选择模式全选／取消全选
- 提交：`781457b`。
- 新增共用 `Features/Shared/SelectAllBar.swift`，显示“已选 X / 共 N 条”和全选按钮；用于历史记录三分段和账本。
- 账本只全选可删除的已批准交易；原批量删除、AI 转录、二次确认均不变。
- 测试：相关 UI 8 项一次通过。

### v1.10 — 2026-11-12 — 修复通知图标与通知文案
- 提交：`472c240`（含用户原有的图标名、开发团队、语言列表修改，经同意一并提交）。
- 图标：原配置指向空的 `AppIcon.appiconset`，改用用户加入的 `Icon_SimpleLedger.icon`。
- 文案：标题改“昨天的账”，正文按触发日的前一新加坡自然日算出笔数和净额；有未处理记录、无记账、读取失败各有固定文案。
- 每次启动、回前台、进入后台都重算待发通知，同一 identifier 原地替换；`dailyFormat` 改为 2。
- 测试：相关单元 77 项、UI 6 项通过。
- 限制：改账后 App 没经过前后台切换就被终止，通知可能仍是旧数字（点开后 App 内实时计算）。

### v1.9 — 2026-11-11 — 待确认页“AI 理解”、设置页版本号与更新日志
- 提交：`c7d2b06`（AI 理解）、`f7137f8`（版本号与更新日志）。
- AI 理解：解析 schema 新增可空 `summary`，存在独立文件 `CandidateSummaries/summaries.json`（用户选方案 A，不改模型），批准或无需入账后删除。
- 版本号：设置页“关于”显示版本（读 `CFBundleShortVersionString`）和更新日志，`ChangelogData.swift` 从 1.0 写到 1.9。
- 测试：AI 理解相关单元 87 项、UI 4 项通过；更新日志单元 2 项、UI 4 项通过（`ChangelogUITests` 首轮定位失败后通过）。

### v1.8 — 2026-11-08 — AI 标题精简、账本金额对齐、账户同步余额
- 提交：`c2cca00`（标题＋金额对齐）、`ff68f4b`（同步余额）。
- 标题：提示词新增标题规则；新增 `CandidateTitleNormalizer.swift` 做确定性清理（去动词／类别词、交通写“起点 → 终点”、店名移入商户）。只影响之后新生成的候选。
- 账本行：金额固定在第一行右侧，标题最多 3 行；有商户时类别行追加“ · 商户”。
- 账户页：显示“上次同步余额（X月X日）”和“当前余额（截至今天）”，列表不再显示初始余额。
- 同步：只在 UserDefaults 存一个时间 `accountBalanceLastSyncAt`；手动同步或每 7 天自动推进到最近一个到期节点；底部显示合计与变化。
- 测试：标题相关单元 103 项、UI 7 项通过；同步相关单元 41 项、UI 12 项通过。

### v1.7 — 2026-11-06～07 — 主页与待确认页界面调整
- 提交：`e5aa17e`（主页布局）、`eed6185`（待确认页）、`e0c7429`（历史按钮紧凑化）、`775d132`（AGENTS 工作方式）。
- 2026-11-06 主页：删除重复的“已保存记录”，历史记录改为长条按钮带待转录数，手动记账改为右下圆形按钮，工具栏只留账本／账户／设置。
- 2026-11-07 待确认页：右上“批准”、左上“保存并退出”、删除底部悬浮栏、“添加候选”移到列表底部。
- 2026-11-07 主页：历史记录长条改为工具栏下方右对齐的紧凑胶囊，带红色角标（未转录＋待确认）。
- 测试：主页调整 524 项单元、49 项 UI（2 项补跑后通过）；待确认页全量 524 项单元、50 项 UI 全部通过；历史按钮相关 UI 13＋1 项通过。

### v1.6 — 2026-11-05 — 每日通知、最终回归、支付习惯
- Stage 28（`2b75115`）：可选每日本地通知，默认新加坡 08:00，可改时／停用；60 天单次通用提醒，每次打开续排；点开显示实时昨日记录与支出。478 单元＋6 UI 通过。
- Stage 29（`60fa216`）：最终综合回归、旧 schema 直升测试、iPhone 交付说明 `DEVICE_DEPLOYMENT.md`；修复最大辅助字号下汇总日期裁切。482 单元＋47 项不同 UI 通过。
- 语义账户推断与本机支付习惯（`658ba17`，Stage 29 后另行授权）：请求带账户别名和类型用途、可选已批准习惯摘要；候选新增两个可空列；设置新增“记住我的支付习惯”“清除支付习惯”。147 单元＋6 UI 通过。

### v1.5 — 2026-11-04 — CSV 导出与两种批量删除
- Stage 25（`d808c47`）：按含首尾日期导出已批准交易为 UTF-8 CSV（20 列，带 BOM），公式样式文本加“文本：”前缀，原生文件保存。361 单元＋4 UI。
- Stage 26（`e82b204`）：导出后可选删除，默认保留；需确认文件已保存＋二次危险确认，只删本次导出的 ID 快照，导出后被改过就整批拒绝。384 单元＋4 UI。
- Stage 27（`7fd841e`）：账本多选批量删除，固定 UUID 和版本、二次确认、整批原子删除；原文／候选／批准凭据保留。407 单元＋5 UI。

### v1.4 — 2026-11-04 — AI 转录、候选批准、恢复防重
- Stage 20（`e74829e`）：OpenAI 设置，Key 存 Keychain（仅本机解锁可访问、不同步），模型白名单，连接测试只查模型信息。207 单元＋4 UI。
- Stage 21（`4a2e087`）：独立语义解析服务，严格结构化输出，本地校验金额／日期／账户／财务一致性。248 单元＋1 UI。
- Stage 22（`f474079`）：用户主动单条／批量转录，新增两个候选实体，历史三分区，防重、取消、中断本地恢复。265 单元＋7 UI。
- Stage 23（`e0de43d`）：候选逐笔编辑／增删、疑问显式解决、单次保存整组批准＋持久凭据，空组“无需入账”。291 单元＋8 UI。
- Stage 24（`0f48e2d`）：按原文独立恢复、保存成功但返回丢失时核对、旧成功／孤立候选防重、按日期未完成查询。336 单元＋5 UI。

### v1.3 — 2026-11-04 — 汇总
- Stage 18（`a96e3f3`）：新加坡日／月汇总、前一自然日、一级分类、支出笔数，只计已批准有效交易。167 单元＋2 UI。
- Stage 19（`61c66f9`）：整年、含首尾自定义范围，收入笔数和个人总笔数，日期判断统一用半开区间。178 单元＋3 UI。

### v1.2 — 2026-11-03～04 — SGD 账户与两层财务
- Stage 13（`b8a67ee`，11-03）：`SGDAccount` 模型（稳定 ID、名称、四种类型、别名、Int64 初始余额）。63 单元。
- Stage 14（`4136311`，11-04）：账户管理界面，收支表单可选账户或未指定。76 单元＋7 UI。
- Stage 15（`17d3bc5`）：两层财务字段（actual＋0～2 条账户变动＋支付方式）、保守幂等迁移、`FinancialEngine` 整数核算。106 单元＋17 UI。
- Stage 16（`d0f4178`）：资金往来（非个人收付、内部转账、余额调整）、部分承担、可展开的账户变化。126 单元＋8 UI。
- Stage 17（`3cba29e`）：财务专项 25 项新测试，修复异常记录被普通编辑重解释、部分新字段缺版本被误迁移两个缺陷。151 单元＋5 UI。

### v1.1 — 2026-11-02～03 — 保存原文、历史记录、来源关联
- Stage 08（`02e1472`，11-02）：独立 `RawEntry` 模型（原文、精确创建时间、五种状态、关联交易 ID）。31 单元＋2 UI。
- Stage 09（`33469bb`，11-02）：首页“保存记录”只写 RawEntry，成功才清空，不调 AI、不入账。36 单元＋4 UI。
- Stage 10（`a251a02`，11-03）：历史记录入口与列表（当时为未转录／已转录两类）。曾因额度中断，恢复后补跑完成。15 单元＋4 UI。
- Stage 11（`44182f2`，11-03）：原文多选批量删除，危险确认，只删选中 ID。48 单元＋7 UI。
- Stage 12（`0ec07cb`，11-03）：交易新增可空来源快照，一条原文对多笔交易，单侧删除安全。58 单元＋2 UI。

### v1.0 — 2026-11-01～02 — 手动记账与账本
- Stage 01–03（`3cf8c3a`，11-01）：仅 iPhone、SwiftUI／SwiftData、简体中文首页、账本／账户／设置导航。2 UI。
- Stage 04（`1b320b9`，11-01）：`LedgerTransaction` 模型，金额 Int64 分，日期按新加坡。5 单元＋2 UI。
- Stage 05（`be27f7c`，11-02）：手动创建交易并本地保存。13 单元＋4 UI。
- Stage 06（`033470c`，11-02）：编辑和删除交易。20 单元＋5 UI。
- Stage 07（`a44132b`，11-02）：按日期分组账本与交易详情。26 单元＋6 UI。

### 文档类更新（不升版本）

- 2026-12-27：新增 `Design/FEATURES_3.10_for-design.md`：按 v3.10 界面代码整理的功能全表，供设计 AI 重做界面用；没改 App 代码，未跑测试。
- 2026-12-09：`DEVICE_DEPLOYMENT.md` 按用户选的 A 缩成短安装说明（Xcode 安装步骤、覆盖安装不删 App），删去停在 Stage 29 的验收流程和 SGD 样例；验收改看 ② 的 3.0 真机清单。提交 `44cb468`。
- 2026-12-09：3.0 收尾第二步（用户授权改 `AGENTS.md` 以外的文档）：本文件 ① 改为当前真实状态，全量测试待办移到 ③ v3.0，换上 3.0 真机清单；`PROJECT_PLAN.txt` 升为 Version 4.3（开头状态行、一.1 单币种改为多币种）；`README.md` 删去币种后的 “and more”、每日提醒改为只写笔数、核对英文界面名称（设置里的 AI 入口是 AI Service，转录按钮是 Convert with AI，Claude 的名称）。提交 `5bc09a0`。
- 2026-12-09：旧真机验证清单作废（手机上 2.12 和 Beta 已于 12-06 删除、只装 3.0，2.10～2.12 的升级、旧数据核对和模型对比不会再发生；3.0 的检查换成 ② 新清单）。原四项如下：
  - （作废）**安装 2.10 并核对旧数据**：①装之前在 App 里导出一份全范围 CSV 作备份（CSV 不能导回 App，只是留底）；②用 Xcode 选同一个 Team、按 ⌘R 覆盖安装，**不要先删 App**；③打开后看历史记录、账本、账户余额和以前一致；④设置→关于显示 2.10；⑤开飞行模式保存一条原文，关掉 App 再打开，原文还在；⑥打开每日通知，第二天早上看通知是否送达、文字是否为“昨天 N 笔支出，共 SGD X”，点开是否进入昨日页面；⑦打开 VoiceOver 走一遍首页→历史→确认入账→撤销（10 秒内）。
  - （作废）**真实 AI 解析抽查**（用你在用的服务商和真实 Key）：把下面几句各保存成一条原文后转录，看是否一次生成、无多余补充提示：“现金减5.8”→支出 5.80、现金 −5.80；“银行卡减12用了券”→支出 12.00，不算优惠；“打车 银行卡余额减18.5”→交通支出 18.50，不是余额调整；“买水 现金减2.3”→支出 2.30；“朋友还我50 现金加50”→资金往来 0、现金 +50；“信用卡返现3块”→银行卡返现收入 3.00；“BCRS 退回 0.5”和“租房押金退回 1000”→押金退款；“退款 15”→其他退款。
  - （作废）**2.11 模型对比**：设置→AI 服务→模型，先选 gpt-5.4 保存，转录同样 10 条真实记录；再选 gpt-6.2-sol 保存，对这 10 条重新转录，比较理解效果；顺带确认两种模型都不报“所选模型不支持当前请求参数”。升级后先看模型一栏是否仍是你原来保存的模型（应不变）。
  - （作废）**2.12 新服务商实测**（用你自己的 Key）：①升级后先看设置→AI 服务：原服务商、模型、API Key 状态都和以前一样；②通义千问：在百炼控制台“新加坡”地域创建 API Key，设置里选通义千问、地域选新加坡、模型 qwen-plus，保存→测试连接应显示成功；再转录“现金减5.8”等 3～5 条，看结果是否和 OpenAI 一致；③故意把地域改成中国北京再测试连接，应提示“与所选地域不匹配”；④DeepSeek：选 deepseek-v4-pro 测试连接并转录几条；⑤自定义：填 Kimi／智谱任一家的 Base URL（如 `https://api.moonshot.cn/v1`）、模型名和 Key，测试连接并转录一条；⑥开飞行模式点测试连接，应提示网络不通，原文不受影响。
- 2026-11-30：用户同意，`PROJECT_PLAN.txt` 升为 Version 4.2：首页状态改为 3.0 在分支开发中；第十四节按实际代码补交通卡／其他单币种、现金名称选填、兑换／转账移到记账页并自动加币种、AI 转账提示指向记账页、新增「按原文自己填」和输入与说明两条（待办改为第 14 条）；本文件补 ① 分支说明、6 处缺的提交号和 ② 5 条 3.0 待办；提交见本条所在提交。
- 2026-11-27：`AGENTS.md` 第十章补第 11 条（3.0 分支用 Beta Bundle ID、发布前改回），用户同意；提交见本条所在提交（后补：`fb4d5fc`）。
- 2026-11-19：`PROJECT_PLAN.txt` 开头状态行的版本由 2.10 更新为 2.12（用户同意）。提交：`6d5a672`。
- 2026-11-19：按用户同意的 v2.12 建议修改规则文档。`AGENTS.md` 第四节补登新增的 Keychain 服务名、AI 服务商原始值和 UserDefaults 键；`PROJECT_PLAN.txt` 第一节第 3 条、第二节第 6 条改为五家服务商（千问选地域、自定义填 Base URL、预设或自定义模型），第八节第 4 条补 json_object 与自动重试一次。提交：`ed58743`。
- 2026-11-13：用户要求提交第二轮设计稿（`UI_SPEC.md` 第 8 节、分类明细／历史记录参考稿与截图、`Design/AppIcon-2026-11/` 图标方案及定稿）。
- 2026-11-13：整理本文件为五段结构，原文备份为 `PROGRESS.backup.md`；`AGENTS.md` 新增编写规范（`8f94b4d`）。
- 2026-11-11：版本号规则写入本文件；2026-11-13 用户同意更新为“大版本由用户决定、小版本每次 +0.1”（`a8a4acd`）。
- 2026-11-07：用户工作方式规则写入 `AGENTS.md`（`775d132`）。
- 2026-11-03：主计划升级 Version 4.0（29 阶段），主计划首次纳入 Git（`89349c1`）。
- 2026-11-02：同步 Version 3.0 两层财务模型（`d2bcf3c`）；切换到 28 阶段计划（`ec2590e`）。
- 2026-11-01：创建 `AGENTS.md` 与本文件（`4c7e4e8`）。

## ④ 已知问题 / 遗留 bug

- v3.10 补记交通费页：系统字号调到最大一档时，日期超出屏幕边缘、只显示一部分；其他字号正常。
- v3.8「其他 AI」：AI 漏抄编号里的校验部分，或提示词是 3.8 之前复制的，改过的原文仍会收下旧结果进「待确认」，要靠用户核对。
- 记录很多时，算一次余额约 0.4 秒（约 8,800 笔，模拟器），账本、账户、保存前核对都要整本读一遍；数据少时感觉不到。

- 3.0 AI 候选提示过时（提示词 1.0 后只剩旧候选）：提示词 1.0 之前存下的候选上仍可能显示“请到账户页「兑换／转账」手动记”（`CandidateIssueText.recordTransferManually`，已存进候选，不能改句），指向的按钮已移到记账页；新转录的候选不再出现这句。
- 3.0 启动图缓存：覆盖安装后 iOS 可能继续显示旧的纯黑启动图，直到系统刷新缓存（一般重启手机后正常；不要为此删除 App，会丢数据）；只影响启动那一瞬间的画面，不影响数据。
- 3.0 金额输入：在模拟器里用电脑键盘打字时，被丢掉的字符之后紧接着那一个键也会丢失；用手指点屏幕数字键盘不受影响。只影响接实体键盘的情况。
- **v2.7 后台转录从未在真机验证**：系统后台通道、锁屏、后台时间耗尽、App 被系统结束后送达结果，都只有模拟器单元测试（模拟解析，不经过真实后台通道）；用户 2026-11-18 决定不单独验证。
- **SPL-01**：开屏期间的数据迁移检查仍在主线程同步执行（v2.8 未改迁移逻辑）；平时无数据要迁移、瞬间完成，若真有大量旧数据要迁移，这段时间笔画和发光会停住。
- **UI-01**：输入相关 UI 测试一直有 `Invalid frame dimension (negative or non-finite).` 运行时警告，测试都通过，根因和视觉影响未查明。
- 构建有 App Intents 元数据跳过警告（项目没用 AppIntents），不影响功能。
- SwiftData 容器打不开时（v2.10 起）只显示“无法打开本机数据”说明页，没有自动修复或重试按钮。
- 首页保存原文、手动增改删、旧单笔删除没有“保存成功但返回丢失”的核对；极端故障下重试可能重复原文。
- 手动增改删和初始余额更正没有全账预检，极端 Int64 组合可能保存后让核算报溢出（读取会安全拒绝，不显示错数）。
- 异常／未来格式的财务数据只保留并阻止编辑，没有修复入口；来源冲突的旧原文不能删除。
- 每日通知连续 45 天以上（v3.10 起，之前 60 天）不打开 App 会停止，需再打开续排；iOS 不保证准点送达。
- 数字通知（v1.10 起）在改账后 App 未经前后台切换就被终止时，可能是上一次的数字。
- iOS 会缓存图标，覆盖安装后通知／主屏可能仍是旧图标，需重启手机。
- CSV：第三方表格可能把极大金额舍入；Excel／WPS／Numbers 实际导入未测。
- SwiftData 字符串桥接会去掉领先 BOM、NUL 后截断，不保证任意控制字符逐字保真（普通中文长文没问题）。
- 支付习惯是粗粒度的（按类别／性质／方向），分不出出租车和公交；旧候选上的过期习惯证据不会后台删除。
- UI 测试偶发：系统文件选择器有时 8 秒内不出现、模拟器键盘偶尔丢字、iPhone 18 Pro 上 UI 测试进程曾被系统 kill（换 iPhone 17 后正常）。
- 从未验证：真机安装、真实 API 语义准确率、实际断网／断电／磁盘耗尽、锁屏 Keychain、通知点击冷启动、完整 VoiceOver、超大账本性能、低于 iOS 27.2 的系统。

## ⑤ 重要决定与原因

- **聊天界面 设置里长期保留「界面」，经典版和 Beta 版并存，默认经典版**（用户 2026-12-27）：可以随时退回；新功能只加在 Beta 版，经典版样子和规则不变，以后留哪个由用户定。
- **聊天界面 AI 判断不出账户时才问，可选“未指定”**（用户 2026-12-27 选推荐，只在 Beta 版，阶段 2）：不漏账户，又不多问。
- **聊天界面 长按撤回不限时间**（用户 2026-12-27 选推荐，只在 Beta 版，阶段 3）：经典版仍是 10 秒；其余检查都保留。
- **聊天界面 在聊天里点「＋」记的账显示“已记 1 笔”**（用户 2026-12-27）：只包括从聊天里记的；账本里改了或删了，这里跟着变。

- **v3.10 早上 8 点的提醒从提前 60 天改为 45 天**（用户 2026-12-26 选推荐）：iPhone 最多排 64 条待发通知，要给交通费提醒的 14 条留位置；`PROJECT_PLAN.txt` 第九节已同步改为 45 天（4.8）。
- **v3.10 当天已有交通费时，通知里填的金额先不存**（用户 2026-12-26 选推荐）：避免重复；会再发提醒，点开由用户决定是否再加一笔。
- **v3.10 通知写明账户和币种**（用户 2026-12-26 选推荐）：在国外时避免把当地金额记成默认账户的币种。
- **v3.10 有多个币种的现金账户不能当默认账户**（用户 2026-12-26 选推荐）：现金没有主币种，无法确定记哪种。

- **v3.8「修改」放在原文卡片里，不放左滑或右滑**（用户 2026-12-25 选推荐）：左滑 4 个太挤，右滑在「待确认」里是确认入账，容易滑错。
- **v3.8 原文改过后，旧的「其他 AI」结果跳过，不加提醒收下**（用户 2026-12-25 选推荐）：避免旧金额配上新原文；校验码由文字算出，不用另存数据。

- **v3.7「其他 AI」表格每格都加引号并给固定行样式**（Claude 决定）：Gemini 数不准连续的空逗号，日期和标题会错列；代价是提示词比最短的写法长约 900 字符，仍比旧版短。
- **v3.7 测试题标准答案和 6 个记法**（用户 2026-12-25 暂按推荐接受）：实际使用发现不对再调整，内容见 ②「v3.7 进度」。

- **v3.6 日期按手机时间**（用户 2026-12-22 决定）：人在国外时按当地日期记；存库仍用原来的格式，旧记录日期不变。
- **v3.6 恢复是整体替换，在下次打开 App 时进行**（Claude 决定）：数据库打开时不能安全换掉；不做合并，避免重复记录和余额算错。
- **v3.6 备份文件不加密**（Claude 决定）：加密要另记密码，忘了就恢复不了；页面上写明要自己保管好。

- **v3.5「其他 AI」的实际扣款沿用 to_amount／to_currency 两列，不加新列**（Claude 决定）：CSV 列不变，旧提示词得到的结果照样能粘贴。

- **v3.4「其他 AI」缺账户时改为提问**（按用户 2026-12-21 要求“只在缺金额或缺账户时问”）：3.1 写的是“没写账户就留空、不要问”，与本次要求冲突，以本次为准；若嫌问得多，可改回留空。
- **v3.4 App 内提示词只加 R7，不删“自己承担10而银行扣20”那条**（Claude 决定）：那条要求原文明确写出两个数，不会自己算份额；R7 在最高优先级一组里，冲突时以 R7 为准。

- **v3.2 跨币种账户变化用候选已有的第二币种字段，不改数据模型**（Claude 决定，用户任务说明要求按现有约定做）：候选的 `secondCurrencyCodeRaw` 原来只给兑换／转账用，个人收支上一直是空的，借来表示“账户变化的币种”不会改变任何已存数据的意思；入账用交易已有的跨币种那一端（和银行卡实际扣款同一套），所以「外币往来」、余额、CSV 都不用改。
- **v3.2 只认一条账户变化**（Claude 决定）：部分承担（自己 10、卡扣 20）这种两条变化的情况仍只用记录本身的币种，避免两条各自换币种的复杂情况。

- **v3.1 粘贴回来的结果进待确认，不直接入账**（用户 2026-12-12 确认任务说明第 8 条）：和 App 内 AI 转录一样，确认后才动余额；所以不用设计稿 03 预览页和 04 标记弹窗。
- **v3.1 只共用与格式无关的记账习惯 R1、R2**（用户 2026-12-12 选推荐 A）：App 内提示词其余规则写死 JSON 字段名，R6 还要求“不要提问”，与新提示词“先问”相反；只共用 R1、R2 则 App 内提示词不变、不用重新实测，代价是新提示词里另写几条英文说明。
- **v3.1 原文编号由原文 UUID 开头几位生成**（用户选推荐 A）：任何时候粘贴都能对上原文，设置页手动粘贴也行，不用另存对应表。
- **v3.1 粘贴的叫法跟 App 现有的走**（用户选推荐 A）：提示条写「待确认」而不是设计稿的「待批准」；英文沿用 3.0 已有的 To Review、Not Converted、Convert All、Recorded、Enter Manually。
- **v3.1 有问题的行照样进待确认**（用户选推荐）：账户、分类对不上先记未指定／其他并提醒核对；读不出日期用原文保存日并提醒；表外币种整条原文不加入（沿用 3.0“绝不默认成别的币种”）；已处理或找不到的原文跳过。
- **v3.1 按原文记账页分类、支付方式留空必选**（用户选推荐 A）：3.0 记账页默认“正餐”“未指定”，设计稿的“还差：分类、支付方式”永远不会出现；只改按原文记账页，首页「＋」不变（阶段 3 实现）。
- **3.0 提示词 1.0：AI 几乎不写疑问，拿不准就填最合理的答案并标出**（用户 2026-12-06 选择）：目标是点转录就有记录；代价是分类、账户、方向偶尔填错，靠卡片上的标记和确认前的核对兜底。写了的疑问仍要点掉才能确认。
- **3.0 提示词 1.0：替人付钱、朋友还钱按「资金往来」，不按兑换／转账**（用户说两者算一类；实现上兑换／转账需要两个自己的账户，代付和还钱只动一个账户，所以落在资金往来，界面写“资金往来（代付、还钱）”），不追踪借贷。
- **3.0 提示词 1.0：跨币种兑换在候选里存两种币种，为此改了数据模型（V3）**（用户选“办法二”）：只存一种币种就没法让 AI 直接填好兑换；新栏可选、旧值不改，升级前快照、核对不一致即换回。
- **3.0 提示词 1.0：表外币种这一条转录失败，不默认成别的币**（用户选）：默认成新币会悄悄记错金额；原文保留，可改写重试或自己填。
- **3.0 提示词 1.0：网络、超时、服务器出错不自动重试，只有格式不对时重发一次**（用户选）：避免重复扣费和长时间卡住；原文保留，可以再点转录。
- **3.0 分支改回正式 Bundle ID，手机上删掉 2.12 和 Beta 后装 3.0**（用户 2026-12-06 要求并两次确认删除）：用户不再需要旧数据；因为是全新安装，2.x→3.0 的升级和清空旧记录在手机上不会发生。之后在 Xcode 里运行本分支会装成正式版“简记”。
- **v3.0「按原文自己填」写和 AI 确认入账一样的完成收据**：「已入账」只认这份收据，照它写就不用改数据模型，也不用放宽判断（放宽会让 2.x 留下的旧来源记录被误判为已入账）；代价是库里分不出这笔是自己填的还是 AI 转录的（2026-11-30，3.0 内部补充，用户确认做法）。
- **3.0 分支整条线用 Beta 的 Bundle ID，而不是只加一个 Beta 构建配置**：在 Xcode 里直接点运行默认用 Debug 配置；整条分支都用 Beta ID，就不会误把 3.0 装成正式版覆盖手机上的 2.12（用户要求两版同时装，2026-11-27）。
- **3.0 开屏期间数据库仍在主线程打开**：工程默认主线程隔离、SwiftData 模型绑定主线程，改到后台要动模型相关代码；改为开屏第一帧后再打开，等待由动画遮住（2026-11-27，3.0 内部修改）。
- **启动时打不开库则丢弃已送达的后台转录结果**：原文保留、下次启动会提示继续转录；原先打不开库时根本不激活后台会话（2026-11-27，3.0 内部修改）。
- **v3.0 兑换／转账自动添加币种**（用户 2026-11-27 要求，冲突处用户选“交通卡／其他仍拦下”）：转入方是现金或银行卡、没有该币种时保存自动加一行；转出方不自动加；入口移到记账页（原地切换，用户选）。
- **v3.0 交通卡、其他只能有一个币种**（用户 2026-11-23 选“全面限制”）：改了 PROPOSAL 3.3“收钱进交通卡／其他自动加币种”和阶段 6“导入自动加币种”对这两类账户的规则，现金不变；这个币种只在界面上叫主币种，库里不存主币种、不进待补充；建好后不能改（用户未答，按推荐与银行卡一致）。
- **v3.0 现金账户名称留空时自动编号**（2026-11-22～23，用户要求“没有重名规则就依次命名”）：原来没有重名规则；留空存“现金”，与未删除账户重名时“现金 2”“现金 3”……，因为 AI 转录和历史交易靠名字对应账户；手动填的名字仍不查重。
- **v3.0 账本不再按所在地筛选**（用户 2026-11-22 要求）：账本一律显示该时间段全部交易，统计按币种分开；用户同意后已改 `PROJECT_PLAN.txt` 十四.5（删去“可按所在地筛选”）。
- **v3.0 底层一个账户行只放一个币种**（方案授权 AI 选择，2026-11-19）：旧账户就是它的 SGD 行、ID 不变，旧交易引用和核算逻辑不用改，迁移风险最低；界面按分组号合并成一张卡。
- **v3.0 删除账户／币种行做成隐藏**（用户选推荐）：2.x 没有删除账户功能；真删会让引用它的历史交易无法核算，隐藏后钱从余额消失、历史照常显示。
- **v3.0 余额不能变负只拦新操作**（用户选推荐）：手机上可能已有负余额，迁移不因此中止；只拦让某币种新变负或更负的操作。
- **v3.0 只有银行卡有主币种**（用户确认裁决＋选推荐）：现金、交通卡、其他都没有，缺币种时支出被拦、收入自动加行；只有银行卡进待补充。
- **v3.0 每日通知只写笔数**（用户选推荐）：多币种金额写不下，与首页“昨天 N 笔支出”一致。
- **v3.0 新记录不再提供“人民币支付”**（用户选推荐）：人民币成为真实币种；旧记录照常显示、编辑，按 SGD 记录保留。
- **v3.0 设置页保留 v2.12 的服务商设置**（用户选推荐）：设计稿 11 画的是旧版 OpenAI 设置，只在最上面加“所在地”。
- **v3.0 旧“账户间转账”按同币种兑换/转账显示，不改数据**（用户选推荐）：符合“两头都是自己账户＝兑换/转账”；代付、非个人收款留在资金往来。
- **v3.0 `SGDAccount` 不改名，`SGDAmount` 改为通用名**（审计结论，用户选推荐）：前者是数据库表名，改名有丢数据风险；后者不存库，改名安全。
- **v3.0 旧记录新栏位留空、读作 SGD／新加坡**（方案建议，用户确认方案）：升级时不改写任何旧记录，比逐条写入更安全，显示效果相同。
- **v3.0 只升级 2.x 格式的库，更老或未知格式拒绝打开且不动文件**（阶段 1）：六个实体自 v1.6（2026-11-05）起未变，所有 2.x 都是第 1 版；对未知格式做推断迁移可能丢列，宁可显示“无法打开本机数据”。
- **v3.0 旧记录清空、从头开始**（用户 2026-11-21 选择，按 PROPOSAL 3.10）：与 `AGENTS.md` 数据红线“不清空数据库”冲突，按用户本次要求执行，红线条文待用户同意后修改；执行细节待确认。阶段 1 的版本化升级照常保留，清空是升级之后、经用户在 App 内明确确认的单独一步。
- **v3.0 兑换／转账两端不再要求相等**（阶段 2，按 SPEC 第 5 节）：两端都手填，同币种差额就是手续费，跨币种金额本来不同；旧转账都是相等的，照常读取。
- **v3.0 余额检查只看当前余额、只拦新变负或更负**（阶段 2，用户确认的规则）：手机上已有的负余额不会让无关的修改被拦；确认入账和撤销同样检查，避免绕过。
- **v3.0 AI 只摘币种词，币种由代码判断**（用户 2026-11-21，PROPOSAL 3.14／ADDENDUM）：模型容易凭所在地或上下文猜币种；代码核对原文里确有这个词、按固定优先级判断，判断不了就请用户确认。
- **v3.0 候选按“账户”而不是“币种行”记账户，入账时再按币种找行**（阶段 5）：模型只需认账户；入账和手动记账同一套规则，银行卡待补充、现金收钱加行都自然成立；3.0 之前的候选用的旧账户号正好就是账户号，照常可用。
- **v3.0 实时 AI 结果缺币种字段就重发，不默认新币**（阶段 5）：缺字段时默认新币会在国外悄悄记错，宁可多重试一次、仍不行保留原文等用户重试。
- **v3.0 导入的记录只作历史，不改账户余额**（用户 2026-11-21 确认，阶段 6）：导入的多是清空前或别处的旧账，再动余额会和现有初始余额重复；统一在核算入口去掉导入记录的账户变化，之后修改、删除也不会改余额。
- **v3.0 导入时账户缺该币种就自动加上（初始余额 0）**（用户 2026-11-21 选择，阶段 6）：比整份拒绝更省事，余额本来就不受导入记录影响，加一行 0 不改变任何金额。
- **v3.0 迁移测试用 2.12 原代码生成的真实库**（阶段 1）：手抄旧结构可能和手机上的不一致，真实库能证明版本识别和迁移在真实格式上成立。

- **v2.11 升级不自动改已保存的模型**（用户确认推荐方案）：默认 gpt-6.2-sol 只对未保存过模型的情况生效，避免悄悄改用户设置；不在列表中的旧模型仍可保留。
- **v2.11 四个 OpenAI 模型统一 effort low**（用户确认推荐方案）：gpt-6.2 系列不接受 none，统一 low 让对比条件一致并控制费用。
- **v2.10 数据模型保留到 3.0 再清理**（用户选推荐项）：用户允许清空数据，但 App 没有 CSV 导入，清空后只能手动重建；3.0 多币种本来就要改模型，现在改等于改两次。旧字段、模板 `Item` 和旧数据迁移代码都保留。
- **v2.10 界面金额统一为 `SGD 1,226.00`**（用户选推荐项）：与 3.0 设计稿一致，3.0 不用再改；CSV 和 AI 提示词不变。
- **v2.10 撤销统一 10 秒**（用户选择）：提示显示时长和存储层上限用同一个常量 `CandidateReviewStore.undoWindow`，不会再出现“提示 6 秒、存储 120 秒”的不一致；代价是 VoiceOver 用户时间较紧。
- **v2.10 “昨天”统一只说支出**（用户选推荐项）：通知标题改“昨日支出”、正文“昨天 N 笔支出，共 SGD X”，与首页和昨日页面同口径；通知不再报收入和净额。与 v1.10 的“笔数和净额”文案不同，以本次为准。
- **v2.10 容器打不开时显示说明页而不闪退**（用户选择）：只显示说明，不自动删库、重建或迁移，避免把可恢复的问题变成数据丢失。
- **v2.10 文档分工**：`PROJECT_PLAN.txt` 写“做什么”，`AGENTS.md` 写“怎么做”，`PROGRESS.md` 写“做到哪”；财务细则只在主计划保留一份，阶段流水账只在 PROGRESS 保留。用户授权本次直接修改三份文档。

- **v2.9 金额一律按实付、分类不确定时 AI 直接给答案**（用户要求）：减少补充确认；代价是分类可能填成“其他”，需用户事后修改。漏填分类本地兜底为其他，但方向填错的分类仍提示，因为那说明 AI 可能整体理解错了。用户确认，v2.9。
- **v2.9 朋友还钱仍按资金往来**（用户选 1B）：不计入个人收入，避免把垫付回款算成收入；与验收用例原写的“收入 50”不同，以用户决定为准。
- **v2.9 原文片段不逐字对应不再提示**（用户选 5A）：DeepSeek／Claude 常改写原文，导致清楚的记录也要核对；完整原文仍作为依据保存，覆盖了 v2.2 “保留并提示核对”的做法。
- **开屏写字速度由真实加载决定，最快 3 秒**：保证“字写完”时一定已加载完；加载先完成时可直接点进首页。用户确认，v2.8。
- **引入 lottie-ios（lottie-spm）**：用户指定用它播放开屏动画；只用于开屏，渐变和发光用 UIKit 图层叠加，不改动画 JSON。用户确认，v2.8。

- **原文和正式交易分开存**：保存原文不调 AI、不入账，离线也能记；删除任一侧不级联删另一侧，避免误删账目。
- **AI 结果必须先存为候选、用户明确批准才入账**：语义再清楚也不自动入账，防止 AI 理解错直接改余额。
- **金额全部用 Int64 分**：不用浮点，避免舍入误差；所有求和防溢出。
- **两层财务（actual＋账户变动）**：代付、转账、部分承担时个人收支和账户变化不相等，必须分开记。
- **人民币只是支付方式，不建 RMB 账户、不查汇率**：只记用户给的 SGD 等值，避免汇率猜测。
- **日期固定 Asia/Singapore，相对日期以原文创建时间为准**：11 月 1 日写的“今天”，11 月 5 日转录仍算 11 月 1 日。
- **旧数据保守迁移**：无法确定含义的旧记录保留原值并标待复核，不补 0、不猜账户；绝不擦库重建，因为用户真机有真实账目。
- **批准凭据独立保存**：删除正式交易后不会因重复点击／重启再次发布同一组。
- **余额每次从初始余额＋有效交易重算，不存累计余额**：避免重复扣款和数据不一致。
- **只导出 CSV，不做 XLSX**；导出后删除只按本次导出的 ID 快照删，不按日期重查，防止误删导出后新增的交易。
- **每日通知用 60 天单次提醒**：为了严格按日防重而不依赖后台；代价是长期不打开会停。
- **v1.10 通知改为带数字文案**（用户明确要求）：与主计划“只发通用提醒”冲突，按本次要求执行；靠前后台切换时重算来减少过时数字。
- **“上次同步余额”按记入时间截断、不存快照**（v1.8）：只存一个同步时间最简单；代价是同步前的账目被编辑后，上次同步余额也会跟着变。
- **“AI 理解”存独立文件而不是加模型字段**（v1.9，用户选方案 A）：不改数据模型、不需迁移。
- **版本号规则**：大版本只在用户明确说“大版本更新”时升（2.0 由用户确定）；其余每次 +0.1，1.9 之后是 1.10 不进位。每次更新同时改 `ChangelogData.swift` 顶部和三个 target 的 `MARKETING_VERSION`。
- **UI 2.0 一次做完 9 步并直接升 2.0**（用户明确授权）：覆盖了“一次一阶段”和“每步升小版本”的旧规则。
- **v2.2 只支持三家服务商、Base URL 固定**：用户收窄范围，不做自定义 URL；旧安装默认视为 OpenAI，免迁移。
- **v2.2 原文片段对不上不再整组失败**（用户同意）：模型常改写原文，整组失败让用户无法继续，改为保留并提示核对。
- **v2.3 一键确认去掉弹窗、加 120 秒撤销**（用户同意）：减少操作步骤，同时保留反悔机会；撤销仅在交易未被改过时允许，保证不丢用户修改。
- **v2.3 待批准“删除”＝标为无需入账**（用户确认）：候选组不真正删除，保留处理凭据，原文之后仍可按规则单独删。
- **v2.3 BCRS 押金并入消费、退押金记“其他收入”**（用户确认）；v2.5 起退押金改记“押金退款”。
- **v2.5 押金退款、返现、退款一律按普通收入**（用户决定）：不做冲抵原支出；复杂分析用户导出 CSV 自行处理。代价是交押金时若没记成支出，退回会让当月收入偏高。与主计划“收入 4 类、退款归其他收入”冲突，按本次要求执行。
- **v2.5 CSV 去掉内部编号**（用户确认 17 列）：方便阅读和交给别的 AI；代价是两笔完全相同的记录在表格里分不出，也不能从表格反查原文。
- **v2.3 图标背景用 Icon Composer 底色而非图片层**：这样深色／着色外观由系统替换背景，效果与设计一致。
- **v2.6 存进数据库并被逐字比对的中文提示不改**（用户确认清单默认方案）：候选待补充提示、恢复提示改字会让手机上已有的待确认候选被误判；代价是这些句子仍保留少量旧用词（如“描述”）。
- **v2.7 转录全部交给系统后台通道**（用户确认）：切后台、锁屏不再中断，回到前台无需重试；代价是请求在系统排队期间 API Key 由系统网络服务暂存，原文临时文件在请求结束后删除。与主计划“保存、后台和联网恢复后都不自动转录”不冲突：仍只有用户点“AI 转录”或“继续转录”才发请求，系统只是把已发出的请求做完。
- **v2.7 上划关闭后的记录标“转录未完成”而不是改回“未转录”状态**：沿用已存库的中断提示原句（v2.6 决定不改），只改显示文字，不改恢复逻辑和数据。
- **改动只跑相关测试，全量只在用户要求时跑**（2026-11-07 用户规则）：节省时间。
