import SwiftUI

/// Shared 2.0 visual building blocks. Presentation only: no reads, writes or
/// financial calculation happen here.
enum AppStyle {
    static let cardRadius: CGFloat = 22
    static let cardSpacing: CGFloat = 10
    static let cardInsets = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
}

extension View {
    /// Independent cards: put each record in its own `Section` of an
    /// `.insetGrouped` list and apply this to the list, so swipe actions keep
    /// the card shape and cards sit 10pt apart.
    func cardList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(AppStyle.cardSpacing)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
    }

    /// A white rounded card outside of `List` (for ScrollView layouts).
    func cardBackground(radius: CGFloat = AppStyle.cardRadius) -> some View {
        background(Color(.secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The blue Liquid Glass capsule used for every primary action.
    func primaryActionStyle() -> some View {
        buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
    }

    /// Floating actions above scrolling content; the content scrolls under it.
    func bottomActionBar<Bar: View>(isPresented: Bool = true,
                                    @ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isPresented {
                bar()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
            }
        }
    }

    /// Full-width label inside a primary capsule.
    func primaryLabelFrame() -> some View {
        font(.headline).frame(maxWidth: .infinity, minHeight: 34)
    }
}

/// Round selection indicator: selected = blue filled check, unselected = grey
/// ring, unavailable = light grey filled circle.
struct SelectionCircle: View {
    enum State { case selected, unselected, unavailable }
    let state: State

    var body: some View {
        Group {
            switch state {
            case .selected:
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .tint)
            case .unselected:
                Image(systemName: "circle").foregroundStyle(Color(.systemGray3))
            case .unavailable:
                Image(systemName: "circle.fill").foregroundStyle(Color(.systemGray5))
            }
        }
        .font(.title2)
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

/// Colour for a signed actual amount: income green, zero secondary, expense primary.
enum AmountStyle {
    static func color(_ cents: Int64?) -> Color {
        guard let cents else { return .secondary }
        if cents > 0 { return .green }
        if cents == 0 { return .secondary }
        return .primary
    }

    /// "−4.50" / "+500.00" / "0.00" without the currency prefix, for list rows.
    static func compact(_ cents: Int64) -> String {
        let formatted = SGDAmount.formatted(cents)
        if cents < 0 { return "−" + formatted.dropFirst() }
        return cents > 0 ? "+" + formatted : formatted
    }

    /// "S$412.60" magnitude text for totals that are always shown unsigned.
    static func magnitude(_ cents: Int64) -> String {
        let formatted = SGDAmount.grouped(cents)
        return "S$" + (cents < 0 ? String(formatted.dropFirst()) : formatted)
    }
}

extension SGDAmount {
    /// Thousands-grouped display text ("1,226.00"), derived from the exact
    /// integer formatting; never used for parsing or arithmetic.
    static func grouped(_ cents: Int64) -> String {
        let plain = formatted(cents)
        let negative = plain.hasPrefix("-")
        let body = negative ? String(plain.dropFirst()) : plain
        let parts = body.split(separator: ".", maxSplits: 1)
        var integer = String(parts[0])
        var groups: [String] = []
        while integer.count > 3 {
            groups.insert(String(integer.suffix(3)), at: 0)
            integer.removeLast(3)
        }
        groups.insert(integer, at: 0)
        let decimals = parts.count > 1 ? "." + parts[1] : ""
        return (negative ? "-" : "") + groups.joined(separator: ",") + decimals
    }
}
