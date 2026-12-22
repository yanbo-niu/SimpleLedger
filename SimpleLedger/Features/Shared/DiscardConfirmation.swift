import SwiftUI

/// 3.6 (用户批准 2026-12-22): a record form with something typed in it asks
/// before closing, and a downward swipe no longer closes it. An untouched form
/// still closes at once.
extension View {
    func discardConfirmation(isPresented: Binding<Bool>, onDiscard: @escaping () -> Void) -> some View {
        alert("放弃已填的内容？", isPresented: isPresented) {
            Button("放弃", role: .destructive, action: onDiscard)
            Button("继续填写", role: .cancel) {}
        } message: {
            Text("刚才填的内容还没有保存。")
        }
    }
}
