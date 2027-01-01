import SwiftUI

/// Beta 版的颜色和字号，深色和浅色都按 `Design/UI-Chat-2026-12`（浅色见 `DESIGN_CHAT_MORE.md` 第 3 节）。
enum ChatStyle {
    static let background = color(dark: 0x000000, light: 0xF4F4F7)
    static let text = color(dark: 0xF5F5F7, light: 0x131316)
    static let bubble = color(dark: 0x2E2E34, light: 0xDCDEE6)
    static let sentText = color(dark: 0xC9C9CF, light: 0x4A4A52)
    static let note = color(dark: 0x98989F, light: 0x66666E)
    static let line = Color(UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 1 : 0, alpha: $0.userInterfaceStyle == .dark ? 0.2 : 0.16) })
    static let card = color(dark: 0x17171A, light: 0xFFFFFF)
    static let chipOn = color(dark: 0xF5F5F7, light: 0x131316)
    static let chipOnText = color(dark: 0x111113, light: 0xFFFFFF)
    /// Filled buttons: only the next step.
    static let action = Color(hex: 0x0A84FF)
    /// Blue words that can be tapped.
    static let link = color(dark: 0x409CFF, light: 0x0060CC)
    static let sendOff = color(dark: 0x3A3A3E, light: 0xDEDEE4)
    static let danger = color(dark: 0xFF6961, light: 0xC4281F)
    static let income = color(dark: 0x30D158, light: 0x1B7F3B)
    static let warning = color(dark: 0xFFB340, light: 0x9A5B00)
    // The ledger page (3.15).
    static let tile = color(dark: 0x1F1F23, light: 0xFFFFFF)
    static let rangeTrack = color(dark: 0x17171A, light: 0xE3E4EA)
    static let rangeText = color(dark: 0xA6A6AE, light: 0x5C5C64)
    static let hairline = Color(UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 1 : 0, alpha: 0.1) })
    static let arrow = color(dark: 0x6A6A6F, light: 0x8A8A92)
    static let bubbleShape = UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 7,
                                                    topTrailingRadius: 22, style: .continuous)

    static func color(dark: Int, light: Int) -> Color {
        Color(UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

private extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// A design size that still follows the system text size.
private struct ChatFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

extension View {
    func chatFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ChatFont(size: size, weight: weight, relativeTo: size < 14 ? .footnote : (size > 20 ? .title2 : .body)))
    }
}

/// "SGD 9.50": small grey code, then the number.
struct ChatAmount: View {
    let currency: String
    let number: String
    let size: CGFloat
    var isIncome = false
    /// The number rolls to a new value instead of being replaced.
    var rolls = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: currency).chatFont(12, .medium).foregroundStyle(ChatStyle.note)
            Text(verbatim: number).chatFont(size, .medium).monospacedDigit()
                .foregroundStyle(isIncome ? ChatStyle.income : ChatStyle.text)
                .contentTransition(rolls && !reducesMotion ? .numericText() : .identity)
                .animation(rolls && !reducesMotion ? ChatMotion.amount : nil, value: number)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// The coin of the app icon; it only ever means "已经记账".
struct ChatCoin: View {
    var body: some View {
        Circle().fill(Color(.sRGB, red: 0.976, green: 0.714, blue: 0.247))
            .overlay {
                Circle().stroke(Color(.sRGB, red: 0.780, green: 0.490, blue: 0.039), lineWidth: 1.8).padding(4)
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }
}

/// A 44pt choice: thin outline, or white with dark text when chosen.
struct ChatChip: View {
    let title: String
    var isOn = false
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).chatFont(16, .medium)
                .foregroundStyle(isOn ? ChatStyle.chipOnText : (isDestructive ? ChatStyle.danger : ChatStyle.text))
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(isOn ? ChatStyle.chipOn : .clear, in: Capsule())
                .overlay { if !isOn { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips from the leading edge, wrapping onto new lines.
struct ChatFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = place(subviews, width: width)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}
