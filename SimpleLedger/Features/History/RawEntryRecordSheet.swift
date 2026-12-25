import SwiftData
import SwiftUI

/// 3.0（2026-11-29）：轻点一条未转录记录弹出的卡片：完整原文，
/// 以及 AI 转录、按原文自己填、删除三个操作。删除照旧在列表里二次确认。
/// 3.8：「修改」在同一张卡片里改文字；保存后回到卡片，不自动转录。
struct RawEntryRecordSheet: View {
    enum Action { case transcribe, fillManually, delete }

    let record: RawEntryHistoryRecord
    let actionsEnabled: Bool
    /// The text was saved; the list reloads behind the card.
    let onEdited: () -> Void
    let onAction: (Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// The saved text shown on the card.
    @State private var text: String
    @State private var draft = ""
    @State private var isEditing = false
    @State private var confirmsDiscard = false
    @State private var saveError: String?
    @State private var detent = PresentationDetent.medium
    @FocusState private var editorFocused: Bool

    init(record: RawEntryHistoryRecord, actionsEnabled: Bool, onEdited: @escaping () -> Void,
         onAction: @escaping (Action) -> Void) {
        self.record = record
        self.actionsEnabled = actionsEnabled
        self.onEdited = onEdited
        self.onAction = onAction
        _text = State(initialValue: record.originalText)
    }

    private var hasUnsavedInput: Bool { isEditing && draft != text }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isEditing { editor } else { card }
        }
        .padding(20)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(hasUnsavedInput)
        .discardConfirmation(isPresented: $confirmsDiscard, onDiscard: endEditing)
        .alert("无法保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("好", role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    // MARK: Card

    @ViewBuilder
    private var card: some View {
        HStack(spacing: 10) {
            Text("原文 · \(RawEntryHistoryPresentation.friendlyTimeText(record.createdAt))")
                .font(.subheadline).foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            Button(action: beginEditing) {
                Text("修改").font(.subheadline.weight(.semibold)).frame(minHeight: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .disabled(!actionsEnabled)
            .accessibilityIdentifier("rawEntrySheetEdit")
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("关闭")
            .accessibilityIdentifier("rawEntrySheetClose")
        }
        ScrollView {
            Text(verbatim: text)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityIdentifier("rawEntrySheetText")
        }
        .scrollBounceBehavior(.basedOnSize)

        VStack(spacing: 10) {
            Button { run(.transcribe) } label: {
                Text("AI 转录").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(.blue)
            .accessibilityIdentifier("rawEntrySheetTranscribe")
            Button { run(.fillManually) } label: {
                Text("按原文自己填").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .accessibilityIdentifier("rawEntrySheetManualFill")
            Button(role: .destructive) { run(.delete) } label: {
                Text("删除这条记录").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderless)
            .padding(.top, 4)
            .accessibilityIdentifier("rawEntrySheetDelete")
        }
        .controlSize(.large)
        .disabled(!actionsEnabled)
    }

    // MARK: Editor

    @ViewBuilder
    private var editor: some View {
        HStack(spacing: 10) {
            Button { if hasUnsavedInput { confirmsDiscard = true } else { endEditing() } } label: {
                Text("取消").font(.subheadline).frame(minHeight: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("rawEntryEditCancel")
            Text("修改原文").font(.headline).lineLimit(1).frame(maxWidth: .infinity)
            Button(action: save) {
                Text("保存").font(.subheadline.weight(.semibold)).frame(minHeight: 30)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(.blue)
            .disabled(!RawEntryTextEditor.canSave(draft, original: text))
            .accessibilityIdentifier("rawEntryEditSave")
        }
        TextEditor(text: $draft)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(10)
            .background(.fill.tertiary, in: .rect(cornerRadius: 16))
            .focused($editorFocused)
            .accessibilityLabel("修改原文")
            .accessibilityIdentifier("rawEntryEditText")
            .onAppear { editorFocused = true }
        Text("记录时间不变，保存后不会自动转录。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func beginEditing() {
        draft = text
        detent = .large
        isEditing = true
    }

    private func endEditing() {
        editorFocused = false
        isEditing = false
        detent = .medium
    }

    private func save() {
        do {
            try RawEntryTextEditor.save(
                draft, for: RawEntrySourceSnapshot(id: record.id, originalText: text, createdAt: record.createdAt),
                in: modelContext.container)
            text = draft
            endEditing()
            onEdited()
        } catch {
            // What was typed stays in the editor.
            saveError = error.localizedDescription
        }
    }

    private func run(_ action: Action) {
        onAction(action)
        dismiss()
    }
}
