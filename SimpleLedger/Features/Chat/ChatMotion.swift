import SwiftUI

/// Beta 版聊天的动画快慢，全部在这里改（3.12）。时间的单位是秒。
nonisolated enum ChatMotion {
    // MARK: 回复逐行出现

    /// 下一行比上一行晚多久开始。
    static let lineGap = 0.1
    /// 一行从看不见到完全显示要多久；比 `lineGap` 长，前后两行会重叠。
    static let lineFade = 0.28
    /// 每一行往上浮多少点。
    static let lineRise: CGFloat = 5
    /// 整段回复最多多久显示完；行数多时自动缩短 `lineGap`。
    static let longestReply = 1.9
    /// 打开“减弱动态效果”或旁白时，整段一起淡入要多久。
    static let plainFade = 0.25

    // MARK: 其他

    /// 发出去的话从输入框弹上来：多久、从下面多远开始。
    static let send = Animation.spring(duration: 0.34, bounce: 0.22)
    static let sendDistance: CGFloat = 44
    /// 滑动回复松手后，这句话弹回原位；“减弱动态效果”时不弹。
    static let swipeBack = Animation.spring(duration: 0.32, bounce: 0.25)
    static let swipeBackPlain = Animation.easeOut(duration: 0.15)
    /// 聊天滚到最下面。
    static let scroll = Animation.smooth(duration: 0.3)
    /// 点「同意」后，卡片变成“已记 N 笔”。
    static let confirm = Animation.smooth(duration: 0.35)
    /// 旧卡片先快快淡出，免得和新内容重叠。
    static let cardLeaves = Animation.easeOut(duration: 0.12)
    /// 改好一笔：金额数字滚动、这一行亮起、亮多久、暗下去。
    static let amount = Animation.snappy(duration: 0.45)
    static let highlightIn = Animation.easeOut(duration: 0.15)
    static let highlightStays = 0.7
    static let highlightOut = Animation.easeInOut(duration: 0.5)
}

/// When each line of one reply appears. A line is one drawn line of text, or a
/// whole block such as a record of the card.
nonisolated struct ChatRevealPlan: Equatable {
    /// The bottom of every line inside the reply, from top to bottom.
    var bottoms: [CGFloat] = []
    /// The first line of each text or block.
    var firstLine: [UUID: Int] = [:]
    /// The most time this reply may take.
    var longest = ChatMotion.longestReply
    /// Everything at once, without movement (减弱动态效果、旁白).
    var isPlain = false

    var fade: Double { isPlain ? ChatMotion.plainFade : min(ChatMotion.lineFade, longest) }
    var gap: Double {
        guard !isPlain, bottoms.count > 1 else { return 0 }
        return min(ChatMotion.lineGap, (longest - fade) / Double(bottoms.count - 1))
    }
    var duration: Double { fade + gap * Double(max(0, bottoms.count - 1)) }

    /// 0 not begun … 1 fully shown.
    func progress(line: Int, at time: Double) -> Double {
        let part = min(1, max(0, (time - gap * Double(line)) / fade))
        return 1 - (1 - part) * (1 - part)
    }

    /// The reply is as tall as the lines that have begun; nil: as it is.
    func height(at time: Double) -> CGFloat? {
        guard !isPlain else { return nil }
        var height: CGFloat = 0
        for (line, bottom) in bottoms.enumerated() {
            // Its room is there before it can be read, so nothing is cut off.
            let opening = min(1, max(0, progress(line: line, at: time) * 1.6))
            guard opening > 0 else { break }
            height += (max(height, bottom) - height) * opening
        }
        return height
    }
}
