import SwiftUI

/// A short notice capsule at the bottom of a page that hides itself after a
/// few seconds (3.0 内部修正：兑换／转账自动添加币种后的“已为 X 添加 JPY”).
struct NoticeToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityIdentifier("noticeToast")
                        .task(id: message) {
                            try? await Task.sleep(for: .seconds(3))
                            withAnimation { self.message = nil }
                        }
                }
            }
            .animation(.default, value: message)
    }
}

extension View {
    func noticeToast(_ message: Binding<String?>) -> some View {
        modifier(NoticeToastModifier(message: message))
    }
}
