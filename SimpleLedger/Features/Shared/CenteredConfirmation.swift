import SwiftUI

/// A yes/no question before something is removed. Beta 版 asks in the middle of
/// the screen; 经典版 keeps its confirmation dialog.
extension View {
    func centeredConfirmation(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
                              @ViewBuilder actions: @escaping () -> some View,
                              @ViewBuilder message: @escaping () -> some View) -> some View {
        modifier(CenteredConfirmation(title: title, isPresented: isPresented, actions: actions, message: message))
    }
}

private struct CenteredConfirmation<Actions: View, Message: View>: ViewModifier {
    let title: LocalizedStringKey
    @Binding var isPresented: Bool
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let message: () -> Message
    @Environment(\.isBeta) private var isBeta

    func body(content: Content) -> some View {
        if isBeta {
            content.alert(title, isPresented: $isPresented, actions: actions, message: message)
        } else {
            content.confirmationDialog(title, isPresented: $isPresented, titleVisibility: .visible,
                                       actions: actions, message: message)
        }
    }
}
