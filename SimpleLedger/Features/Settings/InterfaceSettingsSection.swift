import SwiftUI

/// 设置最上面的「界面」：两个小示意图并排，点一下马上切换，停留在设置页。
struct InterfaceSettingsSection: View {
    @State private var settings = InterfaceSettings.shared
    @Environment(\.isBeta) private var isBeta

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 18) {
                option(.classic, title: "经典版（v\(InterfaceSettings.classicFrozenVersion) 之后不再更新）") { ClassicThumbnail() }
                option(.beta, title: "聊天界面") { BetaThumbnail() }
            }
            .listRowInsets(isBeta ? nil : EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowSeparator(isBeta ? .hidden : .automatic)
            .listRowBackground(Color.clear)
        } header: {
            Text("界面")
        } footer: {
            Text(settings.style == .classic
                 ? "经典版照常能用，但新功能和修复只加在聊天界面。随时可以换，账目和原文是同一份，不会变。"
                 : "用聊天记账。随时可以换，账目和原文是同一份，不会变。").pageNote()
                .accessibilityIdentifier("interfaceNote")
        }
    }

    private func option<Thumbnail: View>(_ style: InterfaceStyle, title: LocalizedStringKey,
                                         @ViewBuilder thumbnail: () -> Thumbnail) -> some View {
        let isOn = settings.style == style
        return Button { if !isOn { settings.style = style } } label: {
            VStack(spacing: 10) {
                thumbnail()
                    .frame(maxWidth: .infinity)
                    .frame(height: 172)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5)
                    }
                    .accessibilityHidden(true)
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                SelectionCircle(state: isOn ? .selected : .unselected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("interface-\(style.rawValue)")
    }
}

/// Plain shapes only; they never show the user's records.
private struct ClassicThumbnail: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ThumbnailLine(width: 34, height: 9, color: .primary)
            RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemFill)).frame(height: 64)
            VStack(alignment: .leading, spacing: 8) {
                ForEach([79, 64, 72], id: \.self) { ThumbnailLine(width: $0, height: 5, color: .secondary) }
            }
            .padding(EdgeInsets(top: 9, leading: 8, bottom: 9, trailing: 8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
    }
}

private struct BetaThumbnail: View {
    var body: some View {
        VStack(spacing: 7) {
            ThumbnailLine(width: 26, height: 6, color: .primary)
            Capsule().fill(Color(.systemFill)).frame(width: 87, height: 16)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 4)
            Capsule().fill(Color(.systemFill)).frame(width: 64, height: 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
            ThumbnailLine(width: 81, height: 6, color: .primary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3)
            Spacer(minLength: 0)
            VStack(spacing: 7) {
                HStack {
                    ThumbnailLine(width: 42, height: 5, color: .secondary)
                    Spacer(minLength: 0)
                    ThumbnailLine(width: 22, height: 9, color: .blue)
                }
                HStack {
                    ForEach(0..<4, id: \.self) { index in
                        ThumbnailLine(width: 8, height: 5, color: index == 0 ? .primary : .secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(8)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(EdgeInsets(top: 14, leading: 12, bottom: 8, trailing: 12))
    }
}

private struct ThumbnailLine: View {
    let width: CGFloat
    let height: CGFloat
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: width, height: height)
    }
}
