import SwiftData
import SwiftUI

/// Beta 版「记录」：所有原文、转录结果和已记的账，按时间排成一个聊天。
struct ChatView: View {
    @Bindable var chat: ChatController
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isNearTop = false
    @State private var isScrolling = false
    /// The chat stays at its end until it is scrolled up by hand.
    @State private var followsEnd = true
    /// While an older page is being added: how far the top of the screen is
    /// from the end of the content, which that page does not change.
    @State private var distanceFromEnd: CGFloat?
    /// The days drawn: those within two screens of what is shown.
    @State private var drawnDays: ClosedRange<Date>?
    @State private var heights = ChatSectionHeights()
    @State private var width: CGFloat = 0
    @State private var location = LocationSettings().current
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let spacing: CGFloat = 10

    private var container: ModelContainer { modelContext.container }

    var body: some View {
        ScrollView {
            // Not lazy: the rows' heights differ too much for a lazy stack to
            // open at the end reliably. Days far from the screen are left out
            // as empty space of their exact height, so a long history stays fast.
            VStack(spacing: Self.spacing) {
                if chat.timeline.hasOlder { olderRow }
                ForEach(chat.sections) { section in
                    if let height = hiddenHeight(section) {
                        Color.clear.frame(height: height).accessibilityHidden(true)
                    } else {
                        VStack(spacing: Self.spacing) {
                            ForEach(section.items) { row($0) }
                        }
                        .onGeometryChange(for: CGSize.self) { $0.size } action: {
                            heights.set($0, for: section, dynamicTypeSize)
                        }
                    }
                }
                statusLines
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            // A tap while a reply appears only shows the rest of it.
            .allowsHitTesting(!chat.reveals.isBusy)
        }
        .contentShape(Rectangle())
        .gesture(TapGesture().onEnded { chat.reveals.finishAll() }, isEnabled: chat.reveals.isBusy)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top < 3 * $0.containerSize.height
        } action: { _, near in isNearTop = near }
        .onScrollGeometryChange(for: ClosedRange<Date>?.self) { [heights, sections = chat.sections] geometry in
            let end = geometry.contentSize.height, margin = 2 * geometry.containerSize.height
            return heights.days(of: sections, from: end - geometry.visibleRect.maxY - margin,
                                to: end - geometry.visibleRect.minY + margin, spacing: Self.spacing)
        } action: { _, days in if let days { drawnDays = days } }
        // What is on screen stays in place when older notes are added above it.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in
            guard let distance = distanceFromEnd else { return }
            distanceFromEnd = nil
            position.scrollTo(y: height - distance)
        }
        // The keyboard and a growing input bar take room from the bottom.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.bottom } action: { _, _ in
            if followsEnd && !isScrolling { scrollToEnd() }
        }
        .onScrollPhaseChange { old, phase, context in
            isScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            if phase == .interacting { followsEnd = false }
            if phase == .idle && old != .animating {
                let geometry = context.geometry
                followsEnd = geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height + geometry.contentInsets.bottom - 40
            }
            // Older notes are read well before the top, once the scrolling has
            // stopped: added under a moving finger they would make it jump.
            if phase == .idle && isNearTop && chat.timeline.hasOlder {
                let geometry = context.geometry
                distanceFromEnd = geometry.contentSize.height - geometry.contentOffset.y - geometry.contentInsets.top
                chat.loadOlder(in: container)
                if chat.loadFailed { distanceFromEnd = nil }
            }
        }
        .foregroundStyle(ChatStyle.text)
        .background(ChatStyle.background)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { ChatInputBar(chat: chat) }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .toolbarVisibility(chat.selection == nil ? .automatic : .hidden, for: .tabBar)
        // Settled elsewhere, or the reminder time has passed while this is open.
        .onChange(of: chat.transport.missingDays) { chat.load(in: container) }
        .onChange(of: chat.scrollRequest) {
            followsEnd = true
            // One turn later, so the new rows are laid out.
            Task { scrollToEnd() }
        }
        // What came by itself is followed only from the end of the chat.
        .onChange(of: chat.followRequest) { if followsEnd { Task { scrollToEnd() } } }
        .task { await refresh() }
        .onAppear { chat.reveals.watch(scenePhase == .active) }
        .onDisappear { chat.reveals.watch(false) }
        .onChange(of: scenePhase) { _, phase in
            chat.reveals.watch(phase == .active)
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
        .sensoryFeedback(.success, trigger: chat.review.lastApproval?.id) { _, new in new != nil }
        .modifier(ChatPresentations(chat: chat))
        // Text put together here carries no language of its own; a phone with
        // Traditional Chinese in its languages would draw "，" in the middle.
        .typesettingLanguage(.init(languageCode: .chinese, script: .hanSimplified))
    }

    private func refresh() async {
        location = LocationSettings().current
        if followsEnd { chat.forgetOlder() }
        await chat.recoverAndLoad(in: container)
    }

    /// Only a day that is far away and unchanged since it was measured is left out.
    private func hiddenHeight(_ section: ChatTimeline.Section) -> CGFloat? {
        guard let drawnDays, !drawnDays.contains(section.id) else { return nil }
        return heights.height(of: section, dynamicTypeSize, width: width)
    }

    private func scrollToEnd() {
        withAnimation(ChatMotion.scroll) { position.scrollTo(edge: .bottom) }
    }

    private var header: some View {
        // Largest text: only the name, clear of the button.
        let isLarge = dynamicTypeSize.isAccessibilitySize
        return VStack(spacing: 2) {
            Text("简记").chatFont(18, .semibold).accessibilityAddTraits(.isHeader)
            if !isLarge {
                Text(verbatim: LocationTable.localizedName(location)).chatFont(13).foregroundStyle(ChatStyle.note)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chatHeader")
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
        .overlay(alignment: .trailing) { headerButton.padding(.trailing, 12) }
        .foregroundStyle(ChatStyle.text)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .background {
            LinearGradient(stops: [.init(color: ChatStyle.background, location: 0),
                                   .init(color: ChatStyle.background, location: 0.88),
                                   .init(color: ChatStyle.background.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        }
    }

    @ViewBuilder
    private var headerButton: some View {
        if chat.selection != nil {
            Button("完成") { chat.selection = nil }
                .chatFont(17, .medium)
                .foregroundStyle(ChatStyle.link)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityIdentifier("chatSelectDone")
        } else {
            Menu {
                Button { chat.startSelecting() } label: {
                    Text("选择多条")
                    Text("转录或删除选中的")
                }
                .disabled(chat.isTranscribing || chat.timeline.untranscribedIDs.isEmpty)
                .accessibilityIdentifier("chatSelect")
                Button { chat.showsGuide = true } label: {
                    Text("AI 记账说明")
                    Text("怎么写更容易认对")
                }
                .accessibilityIdentifier("chatGuide")
            } label: {
                Image(systemName: "ellipsis").font(.title3)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .accessibilityLabel("更多")
            .accessibilityIdentifier("chatMore")
        }
    }

    // MARK: Rows

    private var olderRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("更早的记录").chatFont(13).foregroundStyle(ChatStyle.note)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chatOlder")
    }

    @ViewBuilder
    private func row(_ item: ChatTimeline.Item) -> some View {
        switch item {
        case .day(let day):
            Text(verbatim: ChatText.day(day)).chatFont(13, .medium).foregroundStyle(ChatStyle.note)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
        case .message(let message):
            bubble(message).chatArrives(item.id, chat.reveals)
        case .talk(let line):
            ChatTalkView(line: line, chat: chat).padding(.vertical, 4)
        case .posted(_, let postings):
            ChatReveal(item.id, chat.reveals) { ChatPostedBlock(postings: postings) }.padding(.vertical, 6)
        case .question(let question):
            ChatQuestionView(question: question, chat: chat, id: item.id).padding(.vertical, 4)
        case .card:
            ChatResultCard(chat: chat, id: item.id).padding(.vertical, 6)
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(ChatMotion.cardLeaves)))
        }
    }

    @ViewBuilder
    private func bubble(_ message: ChatMessage) -> some View {
        let canTick = chat.selection != nil && chat.timeline.untranscribedIDs.contains(message.id)
        let bubble = ChatBubble(message: message, isPending: chat.timeline.pendingIDs.contains(message.id),
                                quote: chat.quote(for: message.id),
                                actions: chat.selection == nil ? chat.actions(for: message) : [],
                                isTicked: canTick ? chat.selection?.contains(message.id) : nil,
                                onFill: message.record.canTranscribe && !chat.isTranscribing
                                    ? { chat.fill(message) } : nil) { chat.start($0, on: message, in: container) }
        if canTick {
            Button { chat.toggle(message.id) } label: { bubble.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chat.selection?.contains(message.id) == true ? .isSelected : [])
                .accessibilityIdentifier("chatTick")
        } else {
            bubble
        }
    }

    @ViewBuilder
    private var statusLines: some View {
        if let remaining = chat.remaining {
            HStack {
                Text("正在转录 \(remaining) 条，可以先离开").foregroundStyle(ChatStyle.note)
                    .accessibilityIdentifier("chatTranscribing")
                Spacer()
                // A run handed over by an earlier launch can only finish.
                if chat.transcriber.isProcessing {
                    Button("停止", action: chat.stopTranscribing)
                        .fontWeight(.medium)
                        .foregroundStyle(ChatStyle.link)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("chatStop")
                }
            }
            .chatFont(15)
        }
        if chat.review.lastApproval != nil {
            Button("撤销") { chat.undo(in: container) }
                .chatFont(16, .medium)
                .foregroundStyle(ChatStyle.link)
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

/// Measured heights of the chat's days.
@MainActor
private final class ChatSectionHeights {
    private struct Entry {
        let section: ChatTimeline.Section
        let textSize: DynamicTypeSize
        let size: CGSize
    }
    private var entries: [Date: Entry] = [:]

    func set(_ size: CGSize, for section: ChatTimeline.Section, _ textSize: DynamicTypeSize) {
        entries[section.id] = Entry(section: section, textSize: textSize, size: size)
    }

    func height(of section: ChatTimeline.Section, _ textSize: DynamicTypeSize, width: CGFloat) -> CGFloat? {
        guard let entry = entries[section.id], entry.textSize == textSize, abs(entry.size.width - width) < 1,
              entry.section == section else { return nil }
        return entry.size.height
    }

    /// The days between two distances from the end of the content. Counted
    /// from the end, where every day is measured; days just added at the top
    /// are not yet, and a day without a height is always drawn.
    func days(of sections: [ChatTimeline.Section], from near: CGFloat, to far: CGFloat,
              spacing: CGFloat) -> ClosedRange<Date>? {
        var distance: CGFloat = 0
        var first: Date?, last: Date?
        for section in sections.reversed() {
            guard distance <= far, let entry = entries[section.id] else { break }
            distance += entry.size.height + spacing
            if distance >= near {
                first = section.id
                last = last ?? section.id
            }
        }
        guard let first, let last else { return nil }
        return first...last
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
            .sheet(item: $review.editingSession, onDismiss: { chat.editorClosed(in: modelContext.container) }) { session in
                CandidateEditorView(session: session, skip: chat.skipMessage.map { message in
                    .init(message: message) { try chat.skipRecord(in: modelContext.container) }
                })
            }
            .sheet(item: $chat.fillingNote, onDismiss: { chat.noteFilled(in: modelContext.container) }) { note in
                NoteEntriesView(source: RawEntrySourceSnapshot(id: note.id, originalText: note.originalText,
                                                               createdAt: note.createdAt)) { }
            }
            .sheet(item: $chat.fareEntry, onDismiss: { chat.load(in: modelContext.container) }) { entry in
                TransportFareEntryView(entry: entry, reminder: chat.transport, container: modelContext.container) {
                    chat.fareRecorded($0, in: modelContext.container)
                }
            }
            .sheet(isPresented: $chat.showsGuide) { AIBookkeepingGuideView() }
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
            .alert(deletionTitle, isPresented: $chat.isConfirmingDeletion, presenting: chat.deletion) { deletion in
                Button("取消", role: .cancel) { }
                Button("删除", role: .destructive) { chat.delete(deletion, in: modelContext.container) }
                    .accessibilityIdentifier("chatConfirmDelete")
            } message: { _ in Text("删除后找不回来。") }
            // Here and not at the button, so the row under it may be drawn again.
            .alert("删掉这一笔？", isPresented: $chat.isConfirmingRemoval, presenting: chat.removal) { removal in
                Button("取消", role: .cancel) { }
                Button("删掉", role: .destructive) { chat.remove(removal, in: modelContext.container) }
                    .accessibilityIdentifier("chatConfirmRemove")
            }
            .noticeToast($chat.notice)
    }

    private var deletionTitle: Text {
        let count = chat.deletion?.request.count ?? 1
        return count == 1 ? Text("删除这句话？") : Text("删除这 \(count) 条？")
    }
}
