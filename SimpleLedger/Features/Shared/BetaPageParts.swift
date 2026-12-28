import SwiftUI

/// Beta 版设置类页面共用的几块（screens 62～67）：开头的说明、大数字、蓝色大按钮。
struct BetaIntro: View {
    let text: String

    var body: some View {
        Text(verbatim: text).chatFont(16).foregroundStyle(ChatStyle.note)
            .listRowSeparator(.hidden)
            .betaRowSpacing(top: 0, bottom: 10)
    }
}

/// "86 笔会导出": a large count with a few grey words after it.
struct BetaCount: View {
    let number: String
    let words: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { parts }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { parts }
        }
        .accessibilityElement(children: .combine)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private var parts: some View {
        Text(verbatim: number).chatFont(48, .medium).monospacedDigit().foregroundStyle(ChatStyle.text)
        Text(verbatim: words).chatFont(17).foregroundStyle(ChatStyle.note)
    }
}

/// The page's one filled button, as wide as the page.
struct BetaMainButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(verbatim: title).primaryLabelFrame() }
            .primaryActionStyle()
            .listRowSeparator(.hidden)
            .betaRowSpacing(top: 6, bottom: 6)
    }
}
