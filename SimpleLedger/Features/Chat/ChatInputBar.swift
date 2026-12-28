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
        VStack(spacing: 0) {
            if let composing = chat.composing { strip(composing) }
            inputRow
        }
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
            // The keyboard does not open while the long-press menu is closing.
            .task(id: chat.focusRequest) {
                guard chat.composing != nil else { return }
                isTyping = false
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled, chat.composing != nil { isTyping = true }
            }
            .onChange(of: isTyping) { _, typing in
                if typing && !chat.isTypingFix && !isEditing { chat.showEnd() }
            }
    }

    // MARK: Replying and editing

    private var isEditing: Bool { if case .edit = chat.composing { true } else { false } }

    private func strip(_ composing: ChatController.Composing) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        switch composing {
                        case .reply, .answer: Text("回复")
                        case .edit(let message) where !message.postings.isEmpty: Text("编辑，发送后这句话记的账会撤掉")
                        case .edit: Text("编辑")
                        }
                    }
                    .chatFont(13, .semibold).foregroundStyle(ChatStyle.action)
                    .accessibilityIdentifier("chatComposing")
                    Text(verbatim: text(of: composing)).chatFont(14).foregroundStyle(ChatStyle.sentText).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button { chat.stopComposing() } label: {
                    Image(systemName: "xmark").font(.body).foregroundStyle(ChatStyle.note)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消")
                .accessibilityIdentifier("chatStopComposing")
            }
            .padding(.leading, 20)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            ChatLine()
        }
    }

    private func text(of composing: ChatController.Composing) -> String {
        switch composing {
        case .reply(let message), .edit(let message): message.record.originalText
        case .answer(let question): question.text
        }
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
        } else if isEditing {
            TextField("编辑", text: $chat.editText, axis: .vertical).lineLimit(1...5)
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

    private var canSend: Bool {
        if chat.isTypingFix { return chat.canSendFix }
        return isEditing ? chat.canSendEdit : chat.recorder.canSave
    }

    @ViewBuilder
    private var trailingButton: some View {
        let count = chat.timeline.untranscribedIDs.count
        if !canSend, !chat.isTypingFix, chat.composing == nil, !chat.isTranscribing, !chat.isAsking, count > 0 {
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
