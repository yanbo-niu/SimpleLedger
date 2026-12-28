import SwiftUI

/// Shared 2.0 visual building blocks. Presentation only: no reads, writes or
/// financial calculation happen here.
enum AppStyle {
    static let cardRadius: CGFloat = 22
    static let cardSpacing: CGFloat = 10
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
            .betaAction()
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
