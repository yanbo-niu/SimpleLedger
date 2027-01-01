import SwiftUI

/// Pieces of the chat interface's ledger (`Design/UI-Ledger-2027-01`).
extension View {
    /// One piece of the page, 20pt from the sides, with no line around it.
    func ledgerRow(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
            .listRowSeparator(.hidden)
    }

    /// One row of a day's card. The rows are separate so that a long list stays quick.
    func ledgerCard(isFirst: Bool, isLast: Bool) -> some View {
        padding(.horizontal, 16).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 62)
            .overlay(alignment: .top) {
                if !isFirst { ChatStyle.hairline.frame(height: 0.5).padding(.leading, 16) }
            }
            .background(ChatStyle.card, in: UnevenRoundedRectangle(
                topLeadingRadius: isFirst ? 20 : 0, bottomLeadingRadius: isLast ? 20 : 0,
                bottomTrailingRadius: isLast ? 20 : 0, topTrailingRadius: isFirst ? 20 : 0, style: .continuous))
    }
}

struct LedgerArrow: View {
    let color: Color
    var body: some View {
        Image(systemName: "chevron.right").chatFont(12, .semibold).foregroundStyle(color).accessibilityHidden(true)
    }
}

/// "SGD 25.00": the code small and grey. The number shrinks before it is cut.
struct LedgerAmount: View {
    let currency: String
    let number: String
    let size: CGFloat
    var weight = Font.Weight.medium
    var codeSize: CGFloat = 12
    var color = ChatStyle.text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size > 30 ? 12 : (size > 20 ? 7 : 5)) {
            Text(verbatim: currency).chatFont(codeSize, .medium).foregroundStyle(ChatStyle.note).fixedSize()
            Text(verbatim: number).chatFont(size, weight).monospacedDigit().foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
        }
    }
}

// MARK: The range

/// 昨天 今天 本月 今年 自定义 in one capsule, each as wide as its words need.
struct LedgerRangePicker: View {
    @Binding var range: LedgerRange

    var body: some View {
        ViewThatFits(in: .horizontal) {
            SharedWidth { buttons }
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 0) { buttons } }
                .clipShape(Capsule())
        }
        .padding(4)
        .background(ChatStyle.rangeTrack, in: Capsule())
        .sensoryFeedback(.selection, trigger: range)
    }

    private var buttons: some View {
        ForEach(LedgerRange.allCases) { item in
            let isOn = item == range
            Button { range = item } label: {
                Text(verbatim: item.title).chatFont(15, .medium)
                    .foregroundStyle(isOn ? ChatStyle.chipOnText : ChatStyle.rangeText)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(isOn ? ChatStyle.chipOn : .clear, in: Capsule())
                    // The whole height of the bar can be tapped.
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("range-\(item)")
        }
    }
}

/// A row whose items share the width left over equally.
private struct SharedWidth: Layout {
    private func widths(_ subviews: Subviews) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(.init(width: 0, height: nil)).width }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = widths(subviews).reduce(0, +)
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: max(natural, proposal.width.map { $0.isFinite ? $0 : natural } ?? natural), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = widths(subviews)
        let extra = max(0, bounds.width - widths.reduce(0, +)) / CGFloat(max(subviews.count, 1))
        var x = bounds.minX
        for (view, width) in zip(subviews, widths) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: .init(width: width + extra, height: bounds.height))
            x += width + extra
        }
    }
}

/// 开始 and 结束 side by side; tapping one opens its calendar under them.
struct LedgerDateBlocks: View {
    @Binding var start: Date
    @Binding var end: Date
    @State private var open: End?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum End { case start, end }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(spacing: 8) {
            layout {
                block(String(localized: "开始"), start, .start, id: "summaryStartDate")
                block(String(localized: "结束"), end, .end, id: "summaryEndDate")
            }
            if let open {
                let picker = DatePicker(open == .start ? "开始" : "结束", selection: open == .start ? $start : $end, displayedComponents: .date)
                    .labelsHidden()
                Group {
                    if dynamicTypeSize.isAccessibilitySize { picker.datePickerStyle(.wheel) } else { picker.datePickerStyle(.graphical) }
                }
                .frame(maxWidth: .infinity)
                .id(open)
                .accessibilityIdentifier("ledgerDateCalendar")
            }
        }
    }

    private func block(_ title: String, _ date: Date, _ which: End, id: String) -> some View {
        let calendar = LedgerTransaction.transactionCalendar
        let isThisYear = calendar.isDate(date, equalTo: LedgerClock.now, toGranularity: .year)
        let text = AppDateFormat.string(date, isThisYear ? "M月d日" : "yyyy年M月d日")
        return Button { withAnimation(.snappy) { open = open == which ? nil : which } } label: {
            HStack(spacing: 6) {
                Text(verbatim: title).foregroundStyle(ChatStyle.note).fixedSize()
                Spacer(minLength: 0)
                Text(verbatim: text).foregroundStyle(ChatStyle.text).lineLimit(1).minimumScaleFactor(0.7)
            }
            .chatFont(15)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(ChatStyle.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}

// MARK: The records

/// "12月27日 星期日" and what was spent that day, each currency on its own.
struct LedgerDayHeader: View {
    let title: String
    let totals: [(currency: String, cents: Int64)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                name
                Spacer(minLength: 0)
                HStack(spacing: 12) { amounts }
            }
            HStack(spacing: 12) {
                name
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) { amounts }
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                amounts
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 40)
    }

    private var name: some View {
        Text(verbatim: title).chatFont(15, .semibold).foregroundStyle(ChatStyle.text)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var amounts: some View {
        ForEach(totals, id: \.currency) { total in
            Text(verbatim: Money.display(total.cents, currency: total.currency))
                .chatFont(14).monospacedDigit().foregroundStyle(ChatStyle.note)
                .fixedSize()
                .accessibilityIdentifier("ledgerDayTotal")
        }
    }
}

struct LedgerCardRow: View {
    let text: LedgerCardText
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: text.title).chatFont(17, .medium).foregroundStyle(ChatStyle.text).lineLimit(3)
                if !text.details.isEmpty {
                    Text(verbatim: text.details).chatFont(13).foregroundStyle(ChatStyle.note)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(minWidth: isLarge ? nil : 90, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: isLarge ? .leading : .trailing, spacing: 3) {
                LedgerAmount(currency: text.currency, number: text.number, size: 18, color: color)
                ForEach(Array(text.notes.enumerated()), id: \.offset) { _, note in
                    Text(verbatim: note.text).chatFont(13).monospacedDigit()
                        .foregroundStyle(note.isMissing ? ChatStyle.danger : ChatStyle.note)
                        .multilineTextAlignment(isLarge ? .leading : .trailing)
                }
            }
            .layoutPriority(1)
        }
    }

    private var color: Color {
        switch text.tone {
        case .spending: ChatStyle.text
        case .income: ChatStyle.income
        case .none: ChatStyle.note
        }
    }
}
