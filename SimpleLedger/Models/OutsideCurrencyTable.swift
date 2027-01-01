import Foundation

// =====================================================================
// MARK: - 表外币种（3.15，用户 2027-01-01 批准）
//
// 只用来记一笔**消费（或收入）的原价**，例如“USD 100.00”。它们不是 App 的币种：
// - 不进 `CurrencyTable`，所以没有余额、没有合计、没有币种按钮，也不能开账户、
//   当所在地默认币种、兑换或转账；
// - 必须选一个按自己币种扣款的账户；没填实际扣款前是「待补充」，不进任何合计；
//   填了之后按实际扣的币种和金额、算在消费那天（`CountedAmount`）。
//
// 判断标准只有一条：在不在 `CurrencyTable.all` 里。以后把其中某个币种加进
// `CurrencyTable`，这里会自动让开，但以前用它记的消费也会改按那个币种统计，
// 加之前要先问用户。
//
// 名单是 ISO 4217 里现行的流通货币；`decimals` 是 ISO 规定的小数位。
// =====================================================================

nonisolated struct OutsideCurrency: Hashable, Identifiable, Sendable {
    let code: String
    let chinese: String
    let english: String
    let decimals: Int
    /// Everything that clearly names it: the code, both names and other words.
    let words: [String]

    var id: String { code }
    var localizedName: String { AppText.isChinese ? chinese : english }

    fileprivate init(_ code: String, _ chinese: String, _ english: String, decimals: Int = 2, words: [String] = []) {
        self.code = code
        self.chinese = chinese
        self.english = english
        self.decimals = decimals
        // "100 US dollars", "20 pounds".
        let latin = ([english] + words.filter { $0.allSatisfy(\.isASCII) && $0.last?.isLetter == true }).map { $0 + "s" }
        self.words = [code, chinese, english] + words + latin
    }
}

nonisolated enum OutsideCurrencyTable {
    /// Common ones first, then by code; never one of `CurrencyTable`.
    static let all: [OutsideCurrency] = listed.filter { CurrencyTable.currency($0.code) == nil }

    private static let byCode = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })

    static func currency(_ code: String) -> OutsideCurrency? { byCode[code] }
    static func contains(_ code: String?) -> Bool { code.map { byCode[$0] != nil } ?? false }

    /// Codes that are also English words count only in capitals.
    static let capitalsOnly: Set<String> = ["ALL", "BAM", "BOB", "COP", "CUP", "GEL", "MAD", "MOP", "PEN", "SOS", "TOP", "TRY"]

    private static let listed: [OutsideCurrency] = [
        .init("USD", "美元", "US Dollar", words: ["美金", "美刀", "US$", "U.S. dollar"]),
        .init("EUR", "欧元", "Euro", words: ["€"]),
        .init("GBP", "英镑", "British Pound", words: ["£", "pound sterling", "pound"]),
        .init("HKD", "港元", "Hong Kong Dollar", words: ["港币", "港纸", "HK$"]),
        .init("AUD", "澳大利亚元", "Australian Dollar", words: ["澳元", "澳币", "A$", "AU$", "Aussie dollar"]),
        .init("CAD", "加拿大元", "Canadian Dollar", words: ["加元", "加币", "C$", "CA$"]),
        .init("NZD", "新西兰元", "New Zealand Dollar", words: ["新西兰币", "纽币", "纽元", "NZ$"]),
        .init("THB", "泰铢", "Thai Baht", words: ["泰币", "฿", "baht"]),
        .init("KRW", "韩元", "South Korean Won", decimals: 0, words: ["韩币", "韩圆", "₩", "Korean won", "won"]),
        .init("IDR", "印度尼西亚卢比", "Indonesian Rupiah", words: ["印尼盾", "印尼卢比", "rupiah"]),
        .init("VND", "越南盾", "Vietnamese Dong", decimals: 0, words: ["₫", "dong"]),
        .init("PHP", "菲律宾比索", "Philippine Peso", words: ["菲律宾披索", "₱"]),
        .init("INR", "印度卢比", "Indian Rupee", words: ["₹"]),
        .init("CHF", "瑞士法郎", "Swiss Franc", words: ["瑞郎"]),
        .init("MOP", "澳门币", "Macanese Pataca", words: ["澳门元", "葡币", "MOP$"]),
        .init("BND", "文莱元", "Brunei Dollar", words: ["文莱币"]),
        .init("AED", "阿联酋迪拉姆", "United Arab Emirates Dirham", words: ["阿联酋币"]),
        .init("AFN", "阿富汗尼", "Afghan Afghani"),
        .init("ALL", "阿尔巴尼亚列克", "Albanian Lek"),
        .init("AMD", "亚美尼亚德拉姆", "Armenian Dram"),
        .init("AOA", "安哥拉宽扎", "Angolan Kwanza"),
        .init("ARS", "阿根廷比索", "Argentine Peso"),
        .init("AWG", "阿鲁巴弗罗林", "Aruban Florin"),
        .init("AZN", "阿塞拜疆马纳特", "Azerbaijani Manat"),
        .init("BAM", "波黑可兑换马克", "Bosnia-Herzegovina Convertible Mark"),
        .init("BBD", "巴巴多斯元", "Barbadian Dollar"),
        .init("BDT", "孟加拉塔卡", "Bangladeshi Taka"),
        .init("BHD", "巴林第纳尔", "Bahraini Dinar", decimals: 3),
        .init("BIF", "布隆迪法郎", "Burundian Franc", decimals: 0),
        .init("BMD", "百慕大元", "Bermudan Dollar"),
        .init("BOB", "玻利维亚诺", "Bolivian Boliviano"),
        .init("BRL", "巴西雷亚尔", "Brazilian Real", words: ["雷亚尔"]),
        .init("BSD", "巴哈马元", "Bahamian Dollar"),
        .init("BTN", "不丹努尔特鲁姆", "Bhutanese Ngultrum"),
        .init("BWP", "博茨瓦纳普拉", "Botswanan Pula"),
        .init("BYN", "白俄罗斯卢布", "Belarusian Ruble"),
        .init("BZD", "伯利兹元", "Belize Dollar"),
        .init("CDF", "刚果法郎", "Congolese Franc"),
        .init("CLP", "智利比索", "Chilean Peso", decimals: 0),
        .init("COP", "哥伦比亚比索", "Colombian Peso"),
        .init("CRC", "哥斯达黎加科朗", "Costa Rican Colón"),
        .init("CUP", "古巴比索", "Cuban Peso"),
        .init("CVE", "佛得角埃斯库多", "Cape Verdean Escudo"),
        .init("CZK", "捷克克朗", "Czech Koruna"),
        .init("DJF", "吉布提法郎", "Djiboutian Franc", decimals: 0),
        .init("DKK", "丹麦克朗", "Danish Krone", words: ["丹麦币"]),
        .init("DOP", "多米尼加比索", "Dominican Peso"),
        .init("DZD", "阿尔及利亚第纳尔", "Algerian Dinar"),
        .init("EGP", "埃及镑", "Egyptian Pound"),
        .init("ERN", "厄立特里亚纳克法", "Eritrean Nakfa"),
        .init("ETB", "埃塞俄比亚比尔", "Ethiopian Birr"),
        .init("FJD", "斐济元", "Fijian Dollar"),
        .init("FKP", "福克兰群岛镑", "Falkland Islands Pound"),
        .init("GEL", "格鲁吉亚拉里", "Georgian Lari"),
        .init("GHS", "加纳塞地", "Ghanaian Cedi"),
        .init("GIP", "直布罗陀镑", "Gibraltar Pound"),
        .init("GMD", "冈比亚达拉西", "Gambian Dalasi"),
        .init("GNF", "几内亚法郎", "Guinean Franc", decimals: 0),
        .init("GTQ", "危地马拉格查尔", "Guatemalan Quetzal"),
        .init("GYD", "圭亚那元", "Guyanese Dollar"),
        .init("HNL", "洪都拉斯伦皮拉", "Honduran Lempira"),
        .init("HTG", "海地古德", "Haitian Gourde"),
        .init("HUF", "匈牙利福林", "Hungarian Forint", words: ["福林"]),
        .init("ILS", "以色列新谢克尔", "Israeli New Shekel", words: ["谢克尔", "以色列谢克尔", "₪"]),
        .init("IQD", "伊拉克第纳尔", "Iraqi Dinar", decimals: 3),
        .init("IRR", "伊朗里亚尔", "Iranian Rial"),
        .init("ISK", "冰岛克朗", "Icelandic Króna", decimals: 0),
        .init("JMD", "牙买加元", "Jamaican Dollar"),
        .init("JOD", "约旦第纳尔", "Jordanian Dinar", decimals: 3),
        .init("KES", "肯尼亚先令", "Kenyan Shilling"),
        .init("KGS", "吉尔吉斯斯坦索姆", "Kyrgyz Som"),
        .init("KHR", "柬埔寨瑞尔", "Cambodian Riel", words: ["瑞尔", "riel"]),
        .init("KMF", "科摩罗法郎", "Comorian Franc", decimals: 0),
        .init("KPW", "朝鲜元", "North Korean Won"),
        .init("KWD", "科威特第纳尔", "Kuwaiti Dinar", decimals: 3),
        .init("KYD", "开曼元", "Cayman Islands Dollar"),
        .init("KZT", "哈萨克斯坦坚戈", "Kazakhstani Tenge"),
        .init("LAK", "老挝基普", "Laotian Kip", words: ["老挝币", "基普"]),
        .init("LBP", "黎巴嫩镑", "Lebanese Pound"),
        .init("LKR", "斯里兰卡卢比", "Sri Lankan Rupee"),
        .init("LRD", "利比里亚元", "Liberian Dollar"),
        .init("LSL", "莱索托洛蒂", "Lesotho Loti"),
        .init("LYD", "利比亚第纳尔", "Libyan Dinar", decimals: 3),
        .init("MAD", "摩洛哥迪拉姆", "Moroccan Dirham"),
        .init("MDL", "摩尔多瓦列伊", "Moldovan Leu"),
        .init("MGA", "马达加斯加阿里亚里", "Malagasy Ariary"),
        .init("MKD", "马其顿第纳尔", "Macedonian Denar"),
        .init("MMK", "缅甸元", "Myanmar Kyat", words: ["缅币", "kyat"]),
        .init("MNT", "蒙古图格里克", "Mongolian Tugrik"),
        .init("MRU", "毛里塔尼亚乌吉亚", "Mauritanian Ouguiya"),
        .init("MUR", "毛里求斯卢比", "Mauritian Rupee"),
        .init("MVR", "马尔代夫卢菲亚", "Maldivian Rufiyaa"),
        .init("MWK", "马拉维克瓦查", "Malawian Kwacha"),
        .init("MXN", "墨西哥比索", "Mexican Peso", words: ["墨西哥披索"]),
        .init("MZN", "莫桑比克美提卡", "Mozambican Metical"),
        .init("NAD", "纳米比亚元", "Namibian Dollar"),
        .init("NGN", "尼日利亚奈拉", "Nigerian Naira"),
        .init("NIO", "尼加拉瓜科多巴", "Nicaraguan Córdoba"),
        .init("NOK", "挪威克朗", "Norwegian Krone", words: ["挪威币"]),
        .init("NPR", "尼泊尔卢比", "Nepalese Rupee"),
        .init("OMR", "阿曼里亚尔", "Omani Rial", decimals: 3),
        .init("PAB", "巴拿马巴波亚", "Panamanian Balboa"),
        .init("PEN", "秘鲁索尔", "Peruvian Sol"),
        .init("PGK", "巴布亚新几内亚基那", "Papua New Guinean Kina"),
        .init("PKR", "巴基斯坦卢比", "Pakistani Rupee"),
        .init("PLN", "波兰兹罗提", "Polish Zloty", words: ["兹罗提"]),
        .init("PYG", "巴拉圭瓜拉尼", "Paraguayan Guarani", decimals: 0),
        .init("QAR", "卡塔尔里亚尔", "Qatari Riyal"),
        .init("RON", "罗马尼亚列伊", "Romanian Leu"),
        .init("RSD", "塞尔维亚第纳尔", "Serbian Dinar"),
        .init("RUB", "俄罗斯卢布", "Russian Ruble", words: ["卢布", "₽"]),
        .init("RWF", "卢旺达法郎", "Rwandan Franc", decimals: 0),
        .init("SAR", "沙特里亚尔", "Saudi Riyal"),
        .init("SBD", "所罗门群岛元", "Solomon Islands Dollar"),
        .init("SCR", "塞舌尔卢比", "Seychellois Rupee"),
        .init("SDG", "苏丹镑", "Sudanese Pound"),
        .init("SEK", "瑞典克朗", "Swedish Krona", words: ["瑞典币"]),
        .init("SHP", "圣赫勒拿镑", "St. Helena Pound"),
        .init("SLE", "塞拉利昂新利昂", "Sierra Leonean Leone"),
        .init("SOS", "索马里先令", "Somali Shilling"),
        .init("SRD", "苏里南元", "Surinamese Dollar"),
        .init("SSP", "南苏丹镑", "South Sudanese Pound"),
        .init("STN", "圣多美多布拉", "São Tomé & Príncipe Dobra"),
        .init("SVC", "萨尔瓦多科朗", "Salvadoran Colón"),
        .init("SYP", "叙利亚镑", "Syrian Pound"),
        .init("SZL", "斯威士兰里兰吉尼", "Swazi Lilangeni"),
        .init("TJS", "塔吉克斯坦索莫尼", "Tajikistani Somoni"),
        .init("TMT", "土库曼斯坦马纳特", "Turkmenistani Manat"),
        .init("TND", "突尼斯第纳尔", "Tunisian Dinar", decimals: 3),
        .init("TOP", "汤加潘加", "Tongan Paʻanga"),
        .init("TRY", "土耳其里拉", "Turkish Lira", words: ["里拉"]),
        .init("TTD", "特立尼达和多巴哥元", "Trinidad & Tobago Dollar"),
        .init("TZS", "坦桑尼亚先令", "Tanzanian Shilling"),
        .init("UAH", "乌克兰格里夫纳", "Ukrainian Hryvnia"),
        .init("UGX", "乌干达先令", "Ugandan Shilling", decimals: 0),
        .init("UYU", "乌拉圭比索", "Uruguayan Peso"),
        .init("UZS", "乌兹别克斯坦苏姆", "Uzbekistani Som"),
        .init("VES", "委内瑞拉玻利瓦尔", "Venezuelan Bolívar"),
        .init("VUV", "瓦努阿图瓦图", "Vanuatu Vatu", decimals: 0),
        .init("WST", "萨摩亚塔拉", "Samoan Tala"),
        .init("XAF", "中非法郎", "Central African CFA Franc", decimals: 0),
        .init("XCD", "东加勒比元", "East Caribbean Dollar"),
        .init("XOF", "西非法郎", "West African CFA Franc", decimals: 0),
        .init("XPF", "太平洋法郎", "CFP Franc", decimals: 0),
        .init("YER", "也门里亚尔", "Yemeni Rial"),
        .init("ZAR", "南非兰特", "South African Rand", words: ["兰特", "rand"]),
        .init("ZMW", "赞比亚克瓦查", "Zambian Kwacha"),
        .init("ZWG", "津巴布韦金元", "Zimbabwean Gold"),
    ]
}
