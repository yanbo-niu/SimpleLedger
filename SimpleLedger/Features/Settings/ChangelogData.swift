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
        ChangelogEntry(version: "3.16", date: "2027-01-02", notes: [
            String(localized: "没写是哪种钱、而账户里又没有当地的币种时，简记会先问一句再记。比如在新加坡写“小明微信给了我20”，微信里是人民币，就会问是新币还是人民币。")
        ]),
        ChangelogEntry(version: "3.15", date: "2027-01-02", notes: [
            String(localized: "聊天界面的账本换了新样子：时间范围和币种一眼看得出选了哪个，分类变成小方块，每天的账放在一张卡片里。"),
            String(localized: "回复自己还没转录的话，就是在更正或补充它：两句会一起转录，合成一笔账。比如“稀饭花了3新币现金”，回复“鸡饭”，就记鸡饭 3 新币。回复“还有……”才另记一笔。已经转录的话不能再回复。"),
            String(localized: "买东西可以用 App 里没有的币种了，比如美元、澳元：照原价记下，标为“待补充”，填了实际扣款后，按实际扣的币种和金额算进支出。App 不换算，也不会多出这个币种的账户。"),
            String(localized: "“其他 AI”的提示词更新了，请重新复制一次再用。")
        ]),
        ChangelogEntry(version: "3.14", date: "2027-01-01", notes: [
            String(localized: "聊天里可以滑动回复了：把一句话或简记问你的问题往左或往右滑一下，就开始回复，和长按选“回复”一样。"),
            String(localized: "“给小明20”“转给小明20”现在记成你自己的支出，不再当成代付；“小明给了我20”记成收入。说了替他付、他又给回你的，仍按代付记。"),
            String(localized: "聊天界面里，用外币买东西就是普通支出，不再出现在“外币往来”；那里只放换汇。还没填实际扣款的，在账本的“待补充的消费”里，点一下就能填。"),
            String(localized: "聊天界面的更新日志可以折叠了：每个版本一行，点一下展开或收起。"),
            String(localized: "默认改成聊天界面，不再叫 Beta 版。经典版还留着，可以在设置最上面换回去，但从下个版本起不再更新。")
        ]),
        ChangelogEntry(version: "3.13", date: "2026-12-31", notes: [
            String(localized: "修好了 Beta 版确认卡片：把一笔改成“未指定账户”后，马上点“同意”没反应的问题。"),
            String(localized: "Beta 版里不记最后一句时，简记现在只说“这句不记”，不会让人以为已经记好的也没记。")
        ]),
        ChangelogEntry(version: "3.12", date: "2026-12-31", notes: [
            String(localized: "Beta 版的确认卡片：点任何一笔就能直接改，改完回到卡片，点“同意”才入账。不想记的，在编辑页里点“不记这笔”；原话还留在聊天里。"),
            String(localized: "Beta 版里，简记的回复会从上到下一行一行出现；想马上看全，点一下聊天就行。手机打开“减弱动态效果”时只简单淡入。"),
            String(localized: "修好了 Beta 版聊天里逗号有时偏到中间的问题。")
        ]),
        ChangelogEntry(version: "3.11", date: "2026-12-29", notes: [
            String(localized: "设置最上面新增“界面”：可以选经典版或 Beta 版，随时能换，账目和原文是同一份。默认是经典版，样子和用法不变。"),
            String(localized: "Beta 版用聊天记账：花了什么就说一句，点“转录”后，缺金额或账户会一项一项问你，你点“同意”才入账。"),
            String(localized: "Beta 版的聊天记录一直保留，往上滑能看更早的。长按还没转录的话，可以回复、编辑、选择多条或删除。"),
            String(localized: "Beta 版的账本、账户、手动记账和设置换了新样子，底部四个入口可以按住左右滑。"),
            String(localized: "备份文件会带上 Beta 版的聊天问答；以前的备份照样能恢复。")
        ]),
        ChangelogEntry(version: "3.10", date: "2026-12-27", notes: [
            String(localized: "设置新增“交通费提醒”（默认关闭）：每天到你设的时间，用通知问当天的交通费一共多少。直接在通知里填金额就能记账，不用打开 App；没坐车就点“今天没坐车”。"),
            String(localized: "通知里填的金额看不懂、余额不够或当天已有交通费时，不会入账，会马上再发一条通知说明原因；填过的内容会留着。"),
            String(localized: "主页最下面会提醒最近 3 天漏记的交通费：点一下就能补记，或选“那天没坐车”，一次只问一天。"),
            String(localized: "早上 8 点的每日提醒照常；连续 45 天没打开 App 会停止（以前是 60 天），重新打开就会恢复。")
        ]),
        ChangelogEntry(version: "3.9", date: "2026-12-26", notes: [
            String(localized: "新建和编辑账户：填初始余额时，正在输入的金额不会再被键盘上方的“完成”按钮挡住。")
        ]),
        ChangelogEntry(version: "3.8", date: "2026-12-25", notes: [
            String(localized: "未转录的原文可以修改：轻点一条，在卡片里点“修改”。只改文字，记录时间不变，保存后不会自动转录；转录失败的记录也能改。"),
            String(localized: "“其他 AI”粘贴：复制提示词之后又改过的原文，旧结果不会加入，会提示你重新复制提示词。")
        ]),
        ChangelogEntry(version: "3.7", date: "2026-12-25", notes: [
            String(localized: "“其他 AI”提示词重写：说明更短、更清楚，每条规则只写一次。标题、商家和备注仍用你原文的语言。请重新复制一次提示词再用。"),
            String(localized: "“其他 AI”表格：规定了每种记录每一格放什么，减少日期、标题和店名放错列的情况。"),
            String(localized: "“其他 AI”追问：一条原文里有好几笔、用了不同账户时，没写账户的那一笔会问你。饮料和 BCRS 押金分开写时合成一笔；备注不再写打折、优惠券。")
        ]),
        ChangelogEntry(version: "3.6", date: "2026-12-22", notes: [
            String(localized: "设置新增“备份和恢复”：全部账目、账户、原文和待确认的记录存成一个文件；恢复前先看里面有什么，确认后才替换。备份不含 API Key，文件没有加密，请自己保管好。"),
            String(localized: "账本顶部可以搜索：按内容、商家、备注或金额找，不受日期范围限制。"),
            String(localized: "CSV 导入会跳过账本里已有的记录（可以关掉），每次导入都能整批撤销。"),
            String(localized: "“其他 AI”粘贴：有一行坏了只影响那条原文，其他照常加入，并告诉你是第几行、哪里不对。"),
            String(localized: "记账、编辑和兑换／转账：填了内容再点取消，会先问一句，不会一下全没了。"),
            String(localized: "“今天”“昨天”和每日提醒改为按手机时间，出国时跟着当地走；以前记录的日期不变。")
        ]),
        ChangelogEntry(version: "3.5", date: "2026-12-22", notes: [
            String(localized: "“其他 AI”粘贴：一句话里同时写了价格和实际扣款时（比如“咖喱饭 8 新币，用微信付了 41.33 元人民币”），两个数都会填好，不再进“待补充”。请重新复制一次提示词再用。"),
            String(localized: "“待确认”卡片：直接填金额或选账户时，如果账户是另一种币种，不会再把同一个数字当成实际扣款，而是进“待补充”等你填。"),
            String(localized: "“兑换／转账”：先填金额再改币种时，“到”那一栏不再留着原来币种的数字。"),
            String(localized: "编辑已有记录：改了币种后，会自动换到同一个账户里对应的币种，不用重新选账户才能保存。"),
            String(localized: "记录很多时，打开和切回 App 不再因为准备每日提醒而卡住。"),
            String(localized: "主页输入框：“请写上：消费了什么、金额、币种、付款账户”会一直显示，开始输入后只隐藏下面的例子；主页列表的分隔线两边对齐。"),
            String(localized: "AI 会记住多币种账户里每种币种的付款习惯；记录详情会写明是 CSV 导入还是手动记账；修正几处过时的提示和漏翻的英文。")
        ]),
        ChangelogEntry(version: "3.4", date: "2026-12-21", notes: [
            String(localized: "“其他 AI”提示词：你说的金额就是要记的金额，AI 不会再除以人数、扣优惠或问你的份额（“两个人吃麻辣香锅花了9.3”就记 9.3）；只在缺金额、缺账户或看不出哪个数是金额时才问你。App 内的 AI 转录也按同样规则。"),
            String(localized: "“其他 AI”提示词：遇到不认识的店名、商品、本地说法或缩写，会让 AI 先上网查清楚再选分类；查了还不确定就按最可能的填，并在备注里注明。币种以你写的为准，没写币种才用所在地的默认币种。"),
            String(localized: "主页输入框的灰色提示改为“该写哪些内容”：金额、币种、付款账户、买了什么／在哪买，并附一个例子，开始输入就消失。只是提示，不是必填。")
        ]),
        ChangelogEntry(version: "3.3", date: "2026-12-18", notes: [
            String(localized: "手动记账选了没有这个币种的账户（比如用人民币的微信付新币）时，可以当场填写实际扣款，不用先保存再去“外币往来”补；暂时不知道可以先空着。"),
            String(localized: "“外币往来”没有记录时会显示说明；CSV 导入遇到没填完的兑换／转账，会告诉你怎么改。"),
            String(localized: "整理中文用词和提示：统一为“确认入账”“原文”“支付方式”“左滑／右滑”“每日提醒”等说法，修正小屏上被遮挡、截断或单字换行的文字。")
        ]),
        ChangelogEntry(version: "3.2", date: "2026-12-17", notes: [
            String(localized: "用一种币种消费、从另一种币种的账户付款（比如吃饭 8 新币，用人民币的微信付了 41.33 元）现在可以记了：账户变化按账户自己的币种填，支出照常按新币统计。交通卡和“其他”账户也可以这样用，不再被拦下。"),
            String(localized: "编辑候选时，选了没有这个币种的账户，账户变化会自动换成账户的币种，并关掉“与实际收支同额”；不知道扣了多少可以先空着，确认后进“待补充”，之后再填。"),
            String(localized: "AI 转录：原文同时写了消费金额和实际扣款时，两个数都会直接填好；只写了一个外币金额时，账户扣款标为“待补充”，不再报错。")
        ]),
        ChangelogEntry(version: "3.1", date: "2026-12-12", notes: [
            String(localized: "历史记录新增「其他 AI」：一点就把提示词和未转录的原文复制好，粘贴给你常用的 AI（如 ChatGPT、Claude）。复制 AI 回的表格后回到简记，30 分钟内会自动读取并放进「待确认」，确认后才入账；内容不对只会提示，不加任何记录。在选择模式里只发送选中的原文。"),
            String(localized: "设置 › 导入 新增「从剪贴板粘贴」，可以随时手动粘贴 AI 给的表格，结果同样放进「待确认」。"),
            String(localized: "「按原文记账」可以把一条原文记成好几笔：点「再加一笔」分开填，最后一起保存，有一笔没填好就都不保存。原文固定在页面顶部；分类和支付方式需要自己选，漏填的地方会标红。")
        ]),
        ChangelogEntry(version: "3.0", date: "2026-11-21", notes: [
            String(localized: "多币种：支持新币、日元、人民币、令吉、新台币。一个账户可以有多个币种，各币种分开计算，不会相加。"),
            String(localized: "新增“所在地”设置：记账默认用当地币种；在设置页点一下就能原地切换。账本显示所选时间段的全部记录，各币种分开统计。"),
            String(localized: "外币刷银行卡先记原币金额，进“待补充”，银行扣款后再补实际扣款；“外币往来”页集中查看和补填。"),
            String(localized: "新增“兑换／转账”：在记账页与支出、收入并列，用来在自己的账户之间换汇、取现、转账，手续费照实填两边金额；转入的账户没有这个币种时，保存时自动添加。"),
            String(localized: "AI 解析只照抄原文里写的币种，具体用哪个币种由 App 判断；“$”“¥”按所在地判断，对不上时才请你确认。"),
            String(localized: "导出的 CSV 新增币种、所在地、实际扣款、待补充状态和兑换两端等列。"),
            String(localized: "新增 CSV 导入（设置 › 数据）：只认 3.0 导出的格式，整个文件全导入或全不导入；导入的记录只作历史，计入统计但不改变账户余额。另附一段提示词，可把旧版或别处的账交给 AI 转成这种格式。"),
            String(localized: "首页输入框下方新增 ⓘ“AI 记账说明”，讲清 AI 转录时怎么理解金额、币种、账户和各类收入。"),
            String(localized: "新建现金账户时名称可以不填，自动叫“现金”；已有同名时依次叫“现金 2”“现金 3”。"),
            String(localized: "所有金额输入框统一用数字键盘，只能输入数字和一个小数点、最多两位小数，粘贴的内容也会自动整理。"),
            String(localized: "首页、账本和账户页按新设计重做；升级时按你的确认清空了旧的正式记录，各账户当时的余额作为新的初始余额，原文和未确认的候选都保留。"),
            String(localized: "优化启动体验：减少启动黑屏，缩短开屏动画前的等待。"),
            String(localized: "未转录记录可以照着原文自己填写，不经过 AI：轻点一条看完整原文，或左滑选“自己填”；保存后这条记录移到“已入账”。"),
            String(localized: "AI 转录提示词升级到 1.0：点了转录基本都会给出一条可以确认的记录，拿不准的地方直接填上最合理的答案再标出来，很少再追问。取现、互转、充值、换汇会直接填成「兑换／转账」，替人付钱、朋友还钱填成「资金往来」；看不出收支方向先按支出记并提醒你；日期没写用保存日；格式不对时所有服务商都会自动重发一次；原文写了 App 不支持的币种（如美元、港币）时这条不转录，原文保留。"),
            String(localized: "新增英文界面：App 跟随 iPhone 的语言，也可以在“设置 › 语言 / Language”单独选择。日期按系统格式显示；导出的 CSV 列名和内容跟随语言，导入时中英文都认；AI 转录能看懂中文、英文和中英混写，“AI 理解”用当前语言写。")
        ]),
        ChangelogEntry(version: "2.12", date: "2026-11-19", notes: [
            String(localized: "新增 AI 服务商：通义千问（阿里云百炼，可选新加坡、中国北京、中国香港地域），以及“自定义（OpenAI 兼容）”，可填写 Base URL、模型名和 API Key 接入 Kimi、智谱 GLM、豆包等服务。"),
            String(localized: "每个服务商都可从常用模型中选择，或填写自定义模型名；各服务商的模型和 API Key 分别保存，切换时互不影响。原有设置升级后保持不变。"),
            String(localized: "提高解析稳定性：OpenAI 以外的服务商返回的结果未通过本地校验时，会自动重试一次；仍失败时原文保留，可稍后重试。连接失败时会说明是 API Key、地域、模型名、网络还是额度的问题。")
        ]),
        ChangelogEntry(version: "2.11", date: "2026-11-18", notes: [
            String(localized: "OpenAI 默认模型改为 gpt-6.2-sol，可在设置中从列表选择 gpt-6.2-sol、gpt-6.2-astra、gpt-6.1-terra 或 gpt-5.4；已保存的模型升级后保持不变。"),
            String(localized: "AI 解析使用较低的推理强度，速度更快、费用更低；所选模型不支持请求参数时会显示中文提示，原文不受影响。")
        ]),
        ChangelogEntry(version: "2.10", date: "2026-11-18", notes: [
            String(localized: "内部代码整理与稳定性优化。"),
            String(localized: "金额统一显示为“SGD 12.30”的格式；确认入账后的“撤销”统一保留 10 秒；首页和每日通知中的“昨天”统一只显示支出。")
        ]),
        ChangelogEntry(version: "2.9", date: "2026-11-18", notes: [
            String(localized: "优化 AI 解析：输入的金额一律按实际支付或实际收到处理，不再推算原价、优惠或返现；“现金减 5.8”“银行卡减 12”等写法直接识别为从该账户支出。"),
            String(localized: "减少不必要的补充确认：金额、收支方向和账户清楚时直接生成完整结果，分类等次要信息由 AI 给出最合适的一项，之后仍可修改；只有提到返现、退款、退押金时才归入相应收入分类。")
        ]),
        ChangelogEntry(version: "2.8", date: "2026-11-17", notes: [
            String(localized: "新的开屏动画")
        ]),
        ChangelogEntry(version: "2.7", date: "2026-11-16", notes: [
            String(localized: "提升转录稳定性：转录过程中切换到后台或锁屏，转录不再中断，也不会误显示“转录失败”。"),
            String(localized: "批量转录支持在后台继续完成：所有选中的记录会一次性提交给系统处理，全部完成后发送通知，告知待确认和未成功的条数。"),
            String(localized: "如果在转录过程中从多任务界面关闭了 App，下次打开时会提示未完成的条数，可选择继续转录。")
        ]),
        ChangelogEntry(version: "2.6", date: "2026-11-16", notes: [
            String(localized: "统一并优化全 App 界面文案，表述更规范；功能和已有数据不受影响。")
        ]),
        ChangelogEntry(version: "2.5", date: "2026-11-14", notes: [
            String(localized: "收入新增三个分类：押金退款（BCRS 瓶罐、租房、物品、共享单车等各种押金退回）、银行卡返现、其他退款；手动记账、编辑和 AI 解析都能选用，按普通收入计入，到账账户余额相应增加。"),
            String(localized: "CSV 导出精简：去掉内部编号和代码，只保留日期、类型、分类、金额、币种、支付方式、账户名称、内容、商家、备注等能直接看懂的中文列。")
        ]),
        ChangelogEntry(version: "2.4", date: "2026-11-13", notes: [
            String(localized: "修复：待确认中未识别出交易的记录，在选择“无需入账”后不再显示会报错的“撤销”按钮。"),
            String(localized: "清理不再使用的旧代码和空的图标占位，修正编译警告；不改变任何功能和已有数据。")
        ]),
        ChangelogEntry(version: "2.3", date: "2026-11-13", notes: [
            String(localized: "在账本中轻点支出或收入分类，可查看该分类在所选时间内的每笔交易，并直接修改。"),
            String(localized: "历史记录改版：分为“未转录”和“待批准”两栏（2.6 起称“待确认”），已入账记录移至右上角“…”菜单；每条原文显示为一张卡片，解析出的多笔交易一并显示。"),
            String(localized: "待批准记录轻点“确认”即可入账，短时间内可撤销；也可向右轻扫确认，或一次确认全部信息完整的记录。"),
            String(localized: "缺少折合金额或付款账户时，可直接在卡片中填写或选择；补充完成后提醒自动消失，无需再勾选“已解决”。"),
            String(localized: "改进 AI 解析：提高银行卡扣款、BCRS 瓶罐押金和收入的识别准确率；个别字段不一致时不再导致整条转录失败。"),
            String(localized: "更换 App 图标。")
        ]),
        ChangelogEntry(version: "2.2", date: "2026-11-13", notes: [
            String(localized: "AI 解析支持三家服务商：OpenAI、DeepSeek 和 Claude，可在设置里切换。")
        ]),
        ChangelogEntry(version: "2.1", date: "2026-11-13", notes: [
            String(localized: "账本新增“昨天”范围，轻点首页的昨天统计可直接查看昨天的交易。"),
            String(localized: "账本默认显示今天。"),
            String(localized: "不再显示没有交易的分类，页面更简洁。")
        ]),
        ChangelogEntry(version: "2.0", date: "2026-11-12", notes: [
            String(localized: "全新界面：整体采用接近 iOS 原生的设计风格，悬浮按钮采用玻璃质感，主按钮统一为蓝色。"),
            String(localized: "首页：日期显示在标题下方，输入框更大并显示字数；新增“昨天 N 笔支出”，轻点即可查看账本；右下角圆形“+”按钮用于手动记账。"),
            String(localized: "历史记录：每条记录一张卡片，向左轻扫可直接“AI 转录”或删除；选择模式改为圆形勾选，底部悬浮操作栏。"),
            String(localized: "待确认：无需进入单独页面，原文、AI 理解和每笔候选直接列出，修改后自动保存；可勾选多组一并确认，也可向左轻扫一组直接确认。所有候选仍需你确认后才会入账。"),
            String(localized: "账本：顶部可切换今天／本月／今年／自定义，汇总卡片直接显示支出、收入和净收支，所有分类都会列出；轻点交易可查看资金变动、来源和确认时间。"),
            String(localized: "手动记账：支出／收入／资金往来分段切换，大号金额输入，支付方式改为一排可点的按钮。"),
            String(localized: "账户：顶部显示余额合计和与上次同步的变化；记录余额调整时，只需输入银行 App 中显示的实际余额，简记将自动计算差额。"),
            String(localized: "导出、设置和更新日志页面也换成了新样式。")
        ]),
        ChangelogEntry(version: "1.11", date: "2026-11-12", notes: [
            String(localized: "所有支持选择模式的列表（历史记录、账本）新增全选 / 取消全选功能，并显示“已选 X / 共 N 条”。")
        ]),
        ChangelogEntry(version: "1.10", date: "2026-11-12", notes: [
            String(localized: "修复通知图标：锁屏通知改为显示简记图标，不再显示系统默认图标。"),
            String(localized: "修复通知文案未更新：每日提醒改为直接显示昨天的收支笔数及净支出或净收入；如有未转录或未确认的记录，将优先提醒处理。")
        ]),
        ChangelogEntry(version: "1.9", date: "2026-11-11", notes: [
            String(localized: "待确认页新增“AI 理解”说明：在原始记录下方用一段文字说明 AI 如何填写这几笔交易，方便核对。"),
            String(localized: "设置页底部可以查看当前版本号和更新日志。")
        ]),
        ChangelogEntry(version: "1.8", date: "2026-11-08", notes: [
            String(localized: "AI 生成的账目标题更简短，交通会写成“起点 → 终点”，店名单独放进“商家／地点”。"),
            String(localized: "账本里的金额固定显示在第一行右侧，标题较长时金额也不会换行。"),
            String(localized: "账户页改为显示“上次同步余额”和“当前余额”，可以手动同步，每 7 天也会自动同步一次。"),
            String(localized: "账户页底部新增汇总，可直观查看余额较上次同步的增减。")
        ]),
        ChangelogEntry(version: "1.7", date: "2026-11-07", notes: [
            String(localized: "首页重新布局：移除重复入口，手动记账改为右下角的圆形按钮。"),
            String(localized: "“历史记录”改为右上方的小按钮，有待处理的记录时会显示数量角标。"),
            String(localized: "待确认页的“批准”移到右上角，左上角可以“保存并退出”，“添加候选”放到列表最下方。")
        ]),
        ChangelogEntry(version: "1.6", date: "2026-11-05", notes: [
            String(localized: "新增每日提醒：可选开启，默认每天 08:00 提醒处理昨天的记录并查看昨天的支出。"),
            String(localized: "AI 会参考你以前确认过的付款方式，主动推荐最可能用的账户，你仍然可以随时修改。"),
            String(localized: "设置里可以关闭“记住我的支付习惯”，也可以一键清除，不影响已有账目。"),
            String(localized: "调大系统字号后，汇总页的日期等内容显示更完整。")
        ]),
        ChangelogEntry(version: "1.5", date: "2026-11-04", notes: [
            String(localized: "可以把选定日期范围内的账目导出成 CSV 表格，用 Excel、WPS 或 Numbers 打开。"),
            String(localized: "导出并确认文件已保存后，可以选择删除这批已导出的账目。"),
            String(localized: "账本支持多选，一次删除多笔账目，删除前会再次确认。")
        ]),
        ChangelogEntry(version: "1.4", date: "2026-11-04", notes: [
            String(localized: "新增 AI 转录：在设置里填入自己的 OpenAI API Key 并选择模型，可以测试连接。"),
            String(localized: "在历史记录中选择原文并轻点“AI 转录”，一段文字可自动拆分为多笔交易。"),
            String(localized: "AI 的结果会先放在“待确认”里，你可以逐笔修改、补充或删除，确认无误后再批准入账。"),
            String(localized: "转录失败可以重试，中途退出也能接着处理，不会重复入账。")
        ]),
        ChangelogEntry(version: "1.3", date: "2026-11-04", notes: [
            String(localized: "新增收支汇总：可以按天、按月、按年或自定义日期范围查看收入、支出和各分类金额。")
        ]),
        ChangelogEntry(version: "1.2", date: "2026-11-04", notes: [
            String(localized: "新增账户管理：可以添加银行卡、现金、交通卡等 SGD 账户，设置初始余额，账户余额自动计算。"),
            String(localized: "个人实际收支与账户余额变化分开记录，替别人付钱、账户之间转账、充值交通卡都不会算成自己的消费。"),
            String(localized: "支持人民币支付：只记折合的SGD 金额，不会扣减任何 SGD 账户。"),
            String(localized: "支持余额调整，以及一笔账里自己只承担一部分的情况。")
        ]),
        ChangelogEntry(version: "1.1", date: "2026-11-03", notes: [
            String(localized: "首页改为“保存记录”：可先保存随手记下的文字，无网络时也能保存，之后再整理为交易。"),
            String(localized: "新增“历史记录”，可以查看每条文字和保存时间，也可以多选删除。"),
            String(localized: "一段文字可以对应多笔账目，删除其中一边不会误删另一边。")
        ]),
        ChangelogEntry(version: "1.0", date: "2026-11-02", notes: [
            String(localized: "简记首个版本：支持手动记录收入或支出，选择分类和日期。"),
            String(localized: "账目可以修改和删除。"),
            String(localized: "账本按日期分组显示，点开可以查看每笔账的详情。")
        ])
    ]
}

/// Reads the version from Info.plist (CFBundleShortVersionString, set by Marketing Version).
enum AppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
