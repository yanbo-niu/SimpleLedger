import SwiftUI

/// Beta 版的页面样子（`Design/UI-Chat-2026-12` screens 07、20～27、60～68）：没有卡片，
/// 细线分隔，左右 20 点。只管样子；经典版（`isBeta` 为 false）保持原样。
extension EnvironmentValues {
    /// Set once by `BetaRootView`; the pages and their sheets inherit it.
    @Entry var isBeta = false
}

/// A `Form` that becomes a plain page with hairlines in Beta 版.
struct PageForm<Content: View>: View {
    /// A page of links (设置): names in the text colour, values grey.
    var isMenu = false
    @Environment(\.isBeta) private var isBeta
    @ViewBuilder let content: Content

    var body: some View {
        if isBeta {
            // A Form would keep its cards' side margins.
            if isMenu {
                List { content.betaRows() }.betaPage(BetaMenuContentStyle())
            } else {
                List { content.betaRows() }.betaPage(BetaLabeledContentStyle())
            }
        } else {
            Form { content }
        }
    }
}

/// The same for a `List`.
struct PageList<Content: View>: View {
    @Environment(\.isBeta) private var isBeta
    @ViewBuilder let content: Content

    var body: some View {
        if isBeta {
            List { content.betaRows() }.betaPage(BetaLabeledContentStyle())
        } else {
            List { content }
        }
    }
}

private extension View {
    func betaRows() -> some View {
        listRowBackground(ChatStyle.background)
            .listRowSeparatorTint(ChatStyle.line)
            // One line under every section's title, none after its last row.
            .listRowSeparator(.visible, edges: .top)
            .listSectionSeparator(.hidden, edges: .bottom)
    }

    func betaPage(_ rows: some LabeledContentStyle) -> some View {
        listStyle(.plain)
            .listSectionSpacing(20)
            .scrollContentBackground(.hidden)
            .background(ChatStyle.background)
            .labeledContentStyle(rows)
            .toggleStyle(SwitchToggleStyle(tint: .green))
    }
}

extension View {
    /// Large title on the left with the buttons beside it (Beta 版), or the
    /// page's own large title.
    func pageTitleMode() -> some View { modifier(PageTitleMode(beta: .inlineLarge, classic: .large)) }

    /// A page behind another one: a large title under the back button in Beta 版.
    func innerTitleMode(classic: ToolbarTitleDisplayMode = .inline) -> some View {
        modifier(PageTitleMode(beta: .large, classic: classic))
    }

    /// 保存 and other filled buttons: the same blue as in the chat.
    func betaAction() -> some View { modifier(BetaTint(color: ChatStyle.action)) }

    /// 取消 and toolbar icons: the text colour, not blue.
    func betaPlain() -> some View { modifier(BetaTint(color: ChatStyle.text)) }

    /// A row that does something: blue words. A plain list would show them in the text colour.
    func betaLink() -> some View { modifier(BetaLink()) }

    /// The space above and below a row; its sides stay in line with the others.
    func betaRowSpacing(top: CGFloat = 8, bottom: CGFloat = 8) -> some View {
        listRowInsets(.top, top).listRowInsets(.bottom, bottom)
    }
}

extension View {
    /// The words under a section: small and grey, as the classic list does itself.
    func pageNote() -> some View { modifier(PageNote()) }
}

private struct PageNote: ViewModifier {
    @Environment(\.isBeta) private var isBeta
    func body(content: Content) -> some View {
        if isBeta { content.chatFont(15).foregroundStyle(ChatStyle.note) } else { content }
    }
}

private struct PageTitleMode: ViewModifier {
    let beta: ToolbarTitleDisplayMode
    let classic: ToolbarTitleDisplayMode
    @Environment(\.isBeta) private var isBeta
    func body(content: Content) -> some View {
        content.toolbarTitleDisplayMode(isBeta ? beta : classic)
    }
}

private struct BetaLink: ViewModifier {
    @Environment(\.isBeta) private var isBeta
    func body(content: Content) -> some View {
        if isBeta { content.foregroundStyle(ChatStyle.link) } else { content }
    }
}

private struct BetaTint: ViewModifier {
    @Environment(\.isBeta) private var isBeta
    let color: Color
    func body(content: Content) -> some View {
        if isBeta { content.tint(color) } else { content }
    }
}

/// Grey label on the left, the value in the text colour on the right.
private struct BetaLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        BetaLabeledRow(configuration: configuration, label: ChatStyle.note, value: ChatStyle.text)
    }
}

/// The other way round, for rows that open another page.
private struct BetaMenuContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        BetaLabeledRow(configuration: configuration, label: ChatStyle.text, value: ChatStyle.note)
    }
}

private struct BetaLabeledRow: View {
    let configuration: LabeledContentStyleConfiguration
    let label: Color
    let value: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                configuration.label.foregroundStyle(label)
                configuration.content.foregroundStyle(value)
            }
        } else {
            HStack(spacing: 12) {
                configuration.label.foregroundStyle(label)
                Spacer(minLength: 0)
                configuration.content.foregroundStyle(value).multilineTextAlignment(.trailing)
            }
        }
    }
}

/// Words to switch between: the chosen one in the text colour, the others grey.
struct BetaTabs<Value: Hashable>: View {
    struct Item { let value: Value; let title: String; var label: String?; var id: String? }

    let items: [Item]
    @Binding var selection: Value
    /// Spread over the width, or next to each other from the leading edge.
    var isSpread = true
    var size: CGFloat = 17

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: isSpread ? 0 : 26) {
                ForEach(Array(items.enumerated()), id: \.element.value) { index, item in
                    if index > 0, isSpread { Spacer(minLength: 14) }
                    button(item)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) { ForEach(items, id: \.value) { button($0) } }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func button(_ item: Item) -> some View {
        let isOn = item.value == selection
        return Button { selection = item.value } label: {
            Text(verbatim: item.title).chatFont(size, isOn ? .medium : .regular)
                .foregroundStyle(isOn ? ChatStyle.text : ChatStyle.note)
                .fixedSize()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label ?? item.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(item.id ?? "")
    }
}

/// "SGD 25.00" with a small code and a number that shrinks before it is cut.
struct BetaTotal: View {
    let currency: String
    let number: String
    var size: CGFloat = 44
    var color = ChatStyle.text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size > 30 ? 12 : 8) {
            Text(verbatim: currency).chatFont(size > 30 ? 16 : 13).foregroundStyle(ChatStyle.note)
                .fixedSize()
            Text(verbatim: number).chatFont(size, .medium).monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
        }
    }
}

/// A bold section title on the page, with something small on the right.
struct BetaSectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(verbatim: title).chatFont(18, .semibold).foregroundStyle(ChatStyle.text)
                .accessibilityAddTraits(.isHeader)
            if !isLarge { Spacer(minLength: 0) }
            trailing
        }
        .textCase(nil)
    }
}

extension BetaSectionTitle where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// The value and "›" at the end of a row that opens something.
struct BetaDisclosure: View {
    var value: String?

    var body: some View {
        HStack(spacing: 8) {
            if let value { Text(verbatim: value).foregroundStyle(ChatStyle.note).multilineTextAlignment(.trailing) }
            Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(ChatStyle.note)
        }
    }
}

/// One record: name, "正餐，食堂，DBS", what it does to the accounts, amount.
/// Awaiting its actual charge: a thin bar on the leading edge.
struct BetaRecordRow: View {
    let posting: ChatPosting
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ChatRecordText(title: posting.title, details: posting.subtitle.isEmpty ? [] : [posting.subtitle],
                           changes: posting.movements, titleSize: 17)
                .frame(maxWidth: .infinity, alignment: .leading)
            ChatAmount(currency: posting.currency, number: posting.number, size: 18, isIncome: posting.isIncome)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            if posting.isAwaiting {
                Capsule().fill(ChatStyle.note).frame(width: 3).padding(.vertical, 4).offset(x: -12)
                    .accessibilityLabel("待补充")
                    .accessibilityIdentifier("awaitingMarker")
            }
        }
    }
}

/// 日期 in Beta 版: the date in blue; tapping it opens a calendar under it
/// (wheels at the largest text sizes, where the calendar does not fit).
struct BetaDateRow: View {
    let title: String
    @Binding var date: Date
    var latest: Date?
    let id: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isOpen = false

    var body: some View {
        Button {
            withAnimation { isOpen.toggle() }
        } label: {
            LabeledContent(title) {
                Text(verbatim: TransactionDetailReader.format(date, "yyyy年M月d日")).foregroundStyle(ChatStyle.link)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
        if isOpen {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    picker.datePickerStyle(.wheel)
                } else {
                    picker.datePickerStyle(.graphical)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier(id + "Calendar")
        }
    }

    @ViewBuilder
    private var picker: some View {
        if let latest {
            DatePicker(title, selection: $date, in: ...latest, displayedComponents: .date)
        } else {
            DatePicker(title, selection: $date, displayedComponents: .date)
        }
    }
}

/// Choices laid out openly under a grey title: 分类, 支付方式, 类型.
struct BetaChips<Value: Hashable>: View {
    struct Item: Identifiable { let value: Value; let title: String; var label: String?; var id: Value { value } }

    let title: String
    let items: [Item]
    let selected: Value?
    var isMissing = false
    let choose: (Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty {
                Text(verbatim: title).foregroundStyle(isMissing ? ChatStyle.danger : ChatStyle.note)
            }
            ChatFlow {
                ForEach(items) { item in
                    ChatChip(title: item.title, isOn: item.value == selected) { choose(item.value) }
                        .accessibilityLabel(item.label ?? item.title)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An outlined capsule that opens a menu: the currency, the account.
struct BetaMenuChip<Items: View>: View {
    let title: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            Text(verbatim: title).chatFont(17, .medium).foregroundStyle(ChatStyle.text)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .overlay { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) }
                .contentShape(Capsule())
        }
    }
}
