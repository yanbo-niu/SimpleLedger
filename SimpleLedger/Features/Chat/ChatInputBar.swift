import SwiftData
import SwiftUI

/// The chat's input: one glass block above the system tab bar, or on the
/// keyboard while typing. The chat scrolls behind it.
struct ChatInputBar: View {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @State private var showsManualEntry = false
    @State var sentText = ChatSentText()
    @FocusState private var isTyping: Bool

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        VStack(spacing: 0) {
            if chat.selection != nil {
                selectionPanel
            } else {
                if let composing = chat.composing { strip(composing) } else if showsWritingHint { writingHint }
                inputRow
            }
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

    // MARK: 选择多条

    private var selectionPanel: some View {
        let count = chat.selection?.count ?? 0
        return VStack(spacing: 10) {
            HStack {
                Text("选了 \(count) 条").accessibilityIdentifier("chatSelected")
                Spacer()
                Button(chat.selection == chat.timeline.untranscribedIDs ? "取消全选" : "全选", action: chat.selectAll)
                    .foregroundStyle(ChatStyle.link)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("chatSelectAll")
            }
            .chatFont(16)
            .padding(.horizontal, 6)
            // Large text: one under the other, 转录 first.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { deleteSelected(count); transcribeSelected(count) }
                VStack(spacing: 10) { transcribeSelected(count); deleteSelected(count) }
            }
        }
        .buttonStyle(.plain)
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 14, trailing: 14))
    }

    private func transcribeSelected(_ count: Int) -> some View {
        Button { chat.askHowToTranscribe() } label: {
            Text("转录 \(count) 条").chatFont(17, .semibold).lineLimit(1)
                .foregroundStyle(count > 0 ? Color.white : ChatStyle.note)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(count > 0 ? ChatStyle.action : ChatStyle.sendOff, in: Capsule())
                .contentShape(Capsule())
        }
        .disabled(count == 0)
        .accessibilityIdentifier("chatTranscribeSelected")
    }

    /// Outline only: 转录 is the main step.
    private func deleteSelected(_ count: Int) -> some View {
        Button { chat.askToDeleteSelected(in: container) } label: {
            Text("删除 \(count) 条").chatFont(17, .medium).lineLimit(1)
                .foregroundStyle(count > 0 ? ChatStyle.danger : ChatStyle.note)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay { Capsule().strokeBorder(ChatStyle.line, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .disabled(count == 0)
        .accessibilityIdentifier("chatDeleteSelected")
    }

    // MARK: Writing hint

    /// Only for a new sentence, not for an answer.
    private var showsWritingHint: Bool {
        isTyping && !chat.isTypingFix && chat.typedQuestion == nil && !chat.isWaitingForAnswer
    }

    private var writingHint: some View {
        Text("写上：买了什么、金额、币种、用什么付的").chatFont(13).foregroundStyle(ChatStyle.note)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 0, trailing: 20))
            .accessibilityIdentifier("chatWritingHint")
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
                        case .edit: Text("编辑")
                        }
                    }
                    .chatFont(13, .semibold).foregroundStyle(ChatStyle.link)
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
                .background { ChatSentTextMarker(sentText: sentText).accessibilityHidden(true) }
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
        if let currency = chat.typedQuestion?.amountCurrency { return String(localized: "写 \(currency) 金额") }
        if chat.isWaitingForAnswer { return String(localized: "粘贴回答，或继续记账") }
        return chat.timeline.noteIDs.isEmpty ? String(localized: "例如：麻辣香锅 9.3新币 DBS卡") : String(localized: "花了什么")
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
                    .foregroundStyle(isNext ? Color.white : ChatStyle.text)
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
            Button { sentText.send(chat, in: container) } label: {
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
