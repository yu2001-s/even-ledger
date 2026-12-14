import SwiftUI

/// The server's category keys (docs/DESIGN.md), each with an emoji, a symbol,
/// a chart color and a localized name.
enum ExpenseCategory: String, CaseIterable, Identifiable, Sendable {
    case food, groceries, transport, housing, utilities, entertainment, shopping
    case travel, health, gifts, education, pets, general, payment

    /// Categories a person can pick for an expense.
    static let pickable: [ExpenseCategory] = allCases.filter { $0 != .payment }

    init(key: String) { self = ExpenseCategory(rawValue: key) ?? .general }

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .food: "Food & Drink"
        case .groceries: "Groceries"
        case .transport: "Transport"
        case .housing: "Housing"
        case .utilities: "Utilities"
        case .entertainment: "Entertainment"
        case .shopping: "Shopping"
        case .travel: "Travel"
        case .health: "Health"
        case .gifts: "Gifts"
        case .education: "Education"
        case .pets: "Pets"
        case .general: "General"
        case .payment: "Payment"
        }
    }

    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .groceries: "cart.fill"
        case .transport: "tram.fill"
        case .housing: "house.fill"
        case .utilities: "bolt.fill"
        case .entertainment: "popcorn.fill"
        case .shopping: "bag.fill"
        case .travel: "airplane"
        case .health: "cross.case.fill"
        case .gifts: "gift.fill"
        case .education: "book.fill"
        case .pets: "pawprint.fill"
        case .general: "square.grid.2x2.fill"
        case .payment: "arrow.left.arrow.right"
        }
    }

    /// The category's emoji, shown on a graphite circle.
    var emoji: String {
        switch self {
        case .food: "🍜"
        case .groceries: "🛒"
        case .transport: "🚕"
        case .housing: "🏠"
        case .utilities: "💡"
        case .entertainment: "🎬"
        case .shopping: "🛍️"
        case .travel: "✈️"
        case .health: "💊"
        case .gifts: "🎁"
        case .education: "📚"
        case .pets: "🐾"
        case .general: "🧾"
        case .payment: "💸"
        }
    }

    /// Chart colors, chosen to sit well together on the dark background.
    var color: Color {
        switch self {
        case .food: Color(hex: 0xF9BA2B)
        case .groceries: Color(hex: 0x5AC48A)
        case .transport: Color(hex: 0x5B8DEF)
        case .housing: Color(hex: 0xB98D5E)
        case .utilities: Color(hex: 0x6CCFE0)
        case .entertainment: Color(hex: 0xF07EAA)
        case .shopping: Color(hex: 0xA98BF5)
        case .travel: Color(hex: 0x45C2AE)
        case .health: Color(hex: 0xFF7466)
        case .gifts: Color(hex: 0xF0A06A)
        case .education: Color(hex: 0x8FA4F7)
        case .pets: Color(hex: 0xD2AE84)
        case .general: Color(hex: 0x8E8E95)
        case .payment: Color(hex: 0x5AD08E)
        }
    }

    // MARK: Suggestions

    /// A category guessed from a description such as "午餐", "Uber home" or
    /// "全聯", or nil when nothing matches. Latin keywords match whole words;
    /// Chinese ones match anywhere.
    static func suggest(for description: String) -> ExpenseCategory? {
        let text = description.lowercased()
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let words = Set(text.split { !($0.isLetter || $0.isNumber || $0 == "-") }.map(String.init))
        for (category, keywords) in keywords {
            for keyword in keywords {
                if keyword.unicodeScalars.allSatisfy(\.isASCII) {
                    if keyword.contains(" ") ? text.contains(keyword) : words.contains(keyword) { return category }
                } else if text.contains(keyword) {
                    return category
                }
            }
        }
        return nil
    }

    /// Checked in order, so "hotel breakfast" is travel and "7-11 coffee" groceries.
    private static let keywords: [(ExpenseCategory, [String])] = [
        (.travel, ["機票", "机票", "飯店", "饭店", "酒店", "旅館", "旅馆", "民宿", "住宿", "旅遊", "旅游", "簽證", "签证",
                   "hotel", "hotels", "flight", "flights", "airbnb", "booking", "hostel", "visa", "trip", "airfare"]),
        (.transport, ["計程車", "计程车", "出租車", "出租车", "打車", "打车", "小黃", "捷運", "捷运", "地鐵", "地铁", "高鐵", "高铁",
                      "火車", "火车", "公車", "公交", "客運", "加油", "油錢", "油钱", "停車", "停车", "悠遊卡", "悠游卡", "滴滴",
                      "uber", "lyft", "taxi", "cab", "metro", "subway", "mrt", "train", "bus", "gas", "fuel", "parking", "toll"]),
        (.groceries, ["超市", "全聯", "全联", "家樂福", "家乐福", "好市多", "菜市場", "菜市场", "買菜", "买菜", "盒馬", "盒马",
                      "便利商店", "便利店", "全家", "grocery", "groceries", "supermarket", "costco", "7-11", "familymart", "market"]),
        (.food, ["午餐", "晚餐", "早餐", "早午餐", "宵夜", "咖啡", "飲料", "饮料", "餐廳", "餐厅", "拉麵", "拉面", "火鍋", "火锅",
                 "便當", "便当", "星巴克", "外送", "外卖", "甜點", "甜点", "小吃", "啤酒", "吃飯", "吃饭", "聚餐", "手搖", "奶茶",
                 "lunch", "dinner", "breakfast", "brunch", "coffee", "cafe", "restaurant", "ramen", "sushi", "pizza",
                 "burger", "food", "drinks", "beer", "starbucks", "ubereats", "foodpanda", "snack", "snacks", "bbq"]),
        (.housing, ["房租", "租金", "房貸", "房贷", "管理費", "管理费", "押金", "rent", "mortgage", "deposit"]),
        (.utilities, ["電費", "电费", "水費", "水费", "瓦斯", "燃气", "網路", "网络", "寬頻", "宽带", "電話費", "电话费", "手機費",
                      "话费", "bill", "bills", "electricity", "internet", "wifi", "phone bill", "water bill"]),
        (.entertainment, ["電影", "电影", "唱歌", "遊戲", "游戏", "演唱會", "演唱会", "門票", "门票", "ktv", "movie", "movies",
                          "cinema", "netflix", "spotify", "concert", "game", "games", "disney"]),
        (.shopping, ["購物", "购物", "衣服", "鞋", "淘寶", "淘宝", "蝦皮", "虾皮", "京東", "京东", "shopping", "clothes",
                     "shoes", "uniqlo", "zara", "amazon", "shopee", "ikea", "mall"]),
        (.health, ["藥", "药", "醫院", "医院", "診所", "诊所", "看醫生", "看医生", "牙醫", "牙医", "健身", "doctor", "pharmacy",
                   "medicine", "dentist", "clinic", "hospital", "gym"]),
        (.gifts, ["禮物", "礼物", "紅包", "红包", "生日", "gift", "gifts", "present", "birthday"]),
        (.education, ["學費", "学费", "課程", "课程", "補習", "补习", "書", "书", "tuition", "course", "class", "book", "books"]),
        (.pets, ["寵物", "宠物", "貓", "猫", "狗", "飼料", "饲料", "獸醫", "兽医", "pet", "pets", "vet", "cat", "dog"]),
    ]
}
