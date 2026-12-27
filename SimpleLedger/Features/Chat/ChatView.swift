import SwiftData
import SwiftUI

/// Beta 版「记录」：所有原文、转录结果和已记的账，按时间排成一个聊天。
struct ChatView: View {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isScrolledByHand = false
    @State private var location = LocationSettings().current

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        ScrollView {
            // Not lazy: the rows' heights differ too much for a lazy stack to
            // open at the end reliably, and only loaded pages are in here.
            VStack(spacing: 10) {
                ForEach(chat.timeline.items()) { item in
                    row(item).id(item.id)
                }
                statusLines
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in isScrolledByHand = phase == .interacting || phase == .decelerating }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 60 } action: { _, atTop in
            if atTop && isScrolledByHand { loadOlder() }
        }
        .background(ChatStyle.background)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: chat.scrollRequest) { scrollToEnd() }
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .onChange(of: chat.transcriber.completedCount) { chat.load(in: container) }
        .onReceive(NotificationCenter.default.publisher(for: RawEntryTranscriber.deliveryHandled)) { _ in
            chat.load(in: container)
        }
        .task(id: chat.review.lastApproval?.id) {
            guard let id = chat.review.lastApproval?.id else { return }
            try? await Task.sleep(for: .seconds(CandidateReviewStore.undoWindow))
            if !Task.isCancelled { chat.review.expireUndo(id) }
        }
        .modifier(ChatPresentations(chat: chat))
    }

    private func refresh() async {
        location = LocationSettings().current
        await chat.recoverAndLoad(in: container)
    }

    private func loadOlder() {
        guard chat.timeline.hasOlder, let first = chat.timeline.messages.first?.id.uuidString else { return }
        chat.loadOlder(in: container)
        position.scrollTo(id: first, anchor: .top)
    }

    private func scrollToEnd() {
        withAnimation { position.scrollTo(edge: .bottom) }
    }

    private var header: some View {
        VStack(spacing: 2) {
            Text("简记").chatFont(18, .semibold).accessibilityAddTraits(.isHeader)
            Text(verbatim: LocationTable.localizedName(location)).chatFont(13).foregroundStyle(ChatStyle.note)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .background {
            LinearGradient(stops: [.init(color: ChatStyle.background, location: 0),
                                   .init(color: ChatStyle.background, location: 0.88),
                                   .init(color: ChatStyle.background.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chatHeader")
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: ChatTimeline.Item) -> some View {
        switch item {
        case .day(let day):
            Text(verbatim: ChatText.day(day)).chatFont(13, .medium).foregroundStyle(ChatStyle.note)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
        case .message(let message):
            ChatBubble(message: message, isPending: chat.timeline.pendingIDs.contains(message.id))
        case .posted(_, let postings):
            ChatPostedBlock(postings: postings).padding(.vertical, 6)
        case .card:
            ChatResultCard(chat: chat).padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var statusLines: some View {
        if let remaining = chat.remaining {
            HStack {
                Text("正在转录 \(remaining) 条").foregroundStyle(ChatStyle.note)
                    .accessibilityIdentifier("chatTranscribing")
                Spacer()
                // A run handed over by an earlier launch can only finish.
                if chat.transcriber.isProcessing {
                    Button("停止", action: chat.stopTranscribing)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("chatStop")
                }
            }
            .chatFont(15)
        }
        if chat.review.lastApproval != nil {
            Button("撤销") { chat.undo(in: container) }
                .chatFont(16, .medium)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 26)
                .accessibilityIdentifier("chatUndo")
        }
        if chat.loadFailed {
            HStack {
                Text("请重试读取本机保存的原文。").foregroundStyle(ChatStyle.danger)
                Spacer()
                Button("重试") { Task { await refresh() } }.frame(minHeight: 44)
            }
            .chatFont(15)
        }
    }
}

enum ChatText {
    /// "12月27日 星期日"; another year is written out.
    static func day(_ day: Date, today: Date = LedgerClock.today) -> String {
        let sameYear = LedgerTransaction.transactionCalendar.isDate(day, equalTo: today, toGranularity: .year)
        return AppDateFormat.string(day, sameYear ? "M月d日 EEEE" : "yyyy年M月d日")
    }
}

/// Sheets and alerts of the chat page.
private struct ChatPresentations: ViewModifier {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        @Bindable var review = chat.review
        content
            .sheet(item: $review.editingSession, onDismiss: { chat.load(in: modelContext.container) }) { session in
                CandidateEditorView(session: session)
            }
            .alert("无法完成操作", isPresented: Binding(
                get: { review.errorMessage != nil || chat.errorMessage != nil },
                set: { if !$0 { review.errorMessage = nil; chat.errorMessage = nil } }
            )) {
                Button("好", role: .cancel) {
                    review.errorMessage = nil
                    chat.errorMessage = nil
                    chat.load(in: modelContext.container)
                }
            } message: { Text(verbatim: review.errorMessage ?? chat.errorMessage ?? "") }
            .noticeToast($chat.notice)
    }
}
