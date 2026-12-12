import SwiftUI

/// 3.1 designs 06b／06c: the result of「其他 AI」as a glass capsule above the
/// bottom buttons; a green check when rows were added, an orange warning
/// otherwise. Hides itself after a few seconds.
struct OtherAIToastView: View {
    let toast: OtherAITranscription.Toast
    let onExpire: () -> Void

    var body: some View {
        Label {
            Text(toast.message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: toast.isWarning ? "exclamationmark.triangle" : "checkmark")
                .foregroundStyle(toast.isWarning ? .orange : .green)
                .fontWeight(.semibold)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("otherAIToast")
        .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(4))
            withAnimation { onExpire() }
        }
    }
}
