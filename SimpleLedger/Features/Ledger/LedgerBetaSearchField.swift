import SwiftUI

/// 搜索 in Beta 版 (screen 21): its own field instead of the navigation bar.
struct LedgerBetaSearchField: View {
    @Binding var text: String
    let cancel: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(ChatStyle.note).accessibilityHidden(true)
                TextField("搜内容、商家或金额", text: $text)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ledgerSearchField")
                if !text.isEmpty {
                    Button("清空", systemImage: "xmark.circle.fill") { text = "" }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(ChatStyle.note)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .overlay { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) }
            Button("取消", action: cancel)
                .foregroundStyle(ChatStyle.text)
                .frame(minHeight: 44)
                .accessibilityIdentifier("ledgerSearchCancel")
        }
        .chatFont(17)
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 6, leading: 20, bottom: 8, trailing: 20))
        .background(ChatStyle.background)
        .onAppear { isFocused = true }
    }
}
