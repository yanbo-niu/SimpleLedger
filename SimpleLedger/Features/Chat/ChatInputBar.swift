import SwiftData
import SwiftUI

/// The chat's input: one glass block above the system tab bar, or on the
/// keyboard while typing. The chat scrolls behind it.
struct ChatInputBar: View {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @State private var showsManualEntry = false
    @FocusState private var isTyping: Bool

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        inputRow
            // Like the system's bars; larger text would leave no room to type.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .sheet(isPresented: $showsManualEntry, onDismiss: { chat.load(in: container) }) {
                ManualTransactionView(onSaved: { }, onNotice: { chat.notice = $0 },
                                      onRecorded: { chat.recorded($0, in: container) })
            }
            // 金额 and 内容 are typed here, so the keyboard opens at once.
            // Focus waits one turn: the new field replaces the old one first.
            .onChange(of: chat.fixField) {
                isTyping = false
                if chat.isTypingFix { Task { isTyping = true } }
            }
            .onChange(of: isTyping) { _, typing in if typing && !chat.isTypingFix { chat.showEnd() } }
    }

    // MARK: Input

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Button { showsManualEntry = true } label: {
                Image(systemName: "plus").font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("手动记账")
            .accessibilityIdentifier("chatManualEntry")
            input
                .chatFont(17)
                .focused($isTyping)
                .padding(.vertical, 11)
                .accessibilityIdentifier("chatInput")
            trailingButton
        }
        .padding(6)
    }

    @ViewBuilder
    private var input: some View {
        if chat.fixField == .amount {
            TextField("新的金额", text: $chat.fixText).keyboardType(.decimalPad)
        } else if chat.fixField == .description {
            TextField("新的内容", text: $chat.fixText, axis: .vertical).lineLimit(1...4)
        } else {
            @Bindable var recorder = chat.recorder
            TextField(prompt, text: $recorder.input, axis: .vertical)
                .lineLimit(1...5)
        }
    }

    private var prompt: String {
        if let currency = chat.question?.amountCurrency { return String(localized: "写 \(currency) 金额") }
        return chat.isWaitingForAnswer ? String(localized: "粘贴回答，或继续记账") : String(localized: "花了什么")
    }

    private var canSend: Bool { chat.isTypingFix ? chat.canSendFix : chat.recorder.canSave }

    @ViewBuilder
    private var trailingButton: some View {
        let count = chat.timeline.untranscribedIDs.count
        if !canSend, !chat.isTypingFix, !chat.isTranscribing, !chat.isAsking, count > 0 {
            // Blue belongs to 同意 while a card is waiting, and to 粘贴.
            let isNext = chat.review.groups.isEmpty && !chat.isWaitingForAnswer
            Button {
                isTyping = false
                chat.askHowToTranscribe()
            } label: {
                Text("转录 \(count) 条").chatFont(16, .semibold)
                    .foregroundStyle(isNext ? Color.white : Color.primary)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(isNext ? ChatStyle.action : .clear, in: Capsule())
                    .overlay { if !isNext { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) } }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("chatTranscribe")
        } else {
            Button {
                if chat.isTypingFix { chat.sendFix(in: container) } else { chat.send(in: container) }
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.semibold))
                    .foregroundStyle(canSend ? Color.white : ChatStyle.note)
                    .frame(width: 44, height: 44)
                    .background(canSend ? ChatStyle.action : ChatStyle.sendOff, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(chat.isTypingFix ? "改好" : "发送")
            .accessibilityIdentifier("chatSend")
        }
    }
}
