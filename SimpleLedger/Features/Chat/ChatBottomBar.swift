import SwiftData
import SwiftUI

/// Beta 版的四个入口。
enum ChatTab: String, CaseIterable, Identifiable {
    case record, ledger, accounts, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .record: String(localized: "记录")
        case .ledger: AppDestination.ledger.title
        case .accounts: AppDestination.accounts.title
        case .settings: AppDestination.settings.title
        }
    }

    var systemImage: String {
        switch self {
        case .record: "pencil"
        case .ledger: AppDestination.ledger.systemImage
        case .accounts: AppDestination.accounts.systemImage
        case .settings: AppDestination.settings.systemImage
        }
    }
}

/// One glass block: the input (on 记录) above the four entries. While typing
/// the entries fold away and the input sits on the keyboard.
struct ChatBottomBar: View {
    @Bindable var chat: ChatController
    @Binding var tab: ChatTab
    @Environment(\.modelContext) private var modelContext
    @State private var showsManualEntry = false
    @FocusState private var isTyping: Bool

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        VStack(spacing: 0) {
            if tab == .record { inputRow }
            if tab == .record, !isTyping { ChatLine().padding(.horizontal, 20) }
            if !isTyping { entries }
        }
        // Like the system's bars; larger text would leave no room to type.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .glassEffect(.regular.tint(ChatStyle.background.opacity(0.55)), in: .rect(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, isTyping ? 8 : 0)
        .animation(.snappy(duration: 0.2), value: isTyping)
        .sheet(isPresented: $showsManualEntry, onDismiss: { chat.load(in: container) }) {
            ManualTransactionView(onSaved: { chat.notice = String(localized: "已记 1 笔") },
                                  onNotice: { chat.notice = $0 })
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
            TextField("花了什么", text: $recorder.input, axis: .vertical).lineLimit(1...5)
        }
    }

    private var canSend: Bool { chat.isTypingFix ? chat.canSendFix : chat.recorder.canSave }

    @ViewBuilder
    private var trailingButton: some View {
        let count = chat.timeline.untranscribedIDs.count
        if !canSend, !chat.isTypingFix, !chat.isTranscribing, count > 0 {
            // Blue belongs to 同意 while a card is waiting.
            let isNext = chat.review.groups.isEmpty
            Button {
                isTyping = false
                chat.transcribe(in: container)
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

    // MARK: Entries

    private var entries: some View {
        HStack(spacing: 0) {
            ForEach(ChatTab.allCases) { entry in
                Button { tab = entry } label: {
                    VStack(spacing: 4) {
                        Image(systemName: entry.systemImage).font(.system(size: 19)).frame(height: 21)
                        Text(verbatim: entry.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(tab == entry ? Color.primary : ChatStyle.note)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.title)
                .accessibilityAddTraits(tab == entry ? .isSelected : [])
                .accessibilityIdentifier("chatTab-\(entry.rawValue)")
                .accessibilityShowsLargeContentViewer { Label(entry.title, systemImage: entry.systemImage) }
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}
