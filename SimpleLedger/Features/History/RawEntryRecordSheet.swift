import SwiftUI

/// 3.0（2026-11-29）：轻点一条未转录记录弹出的卡片：完整原文，
/// 以及 AI 转录、按原文自己填、删除三个操作。删除照旧在列表里二次确认。
struct RawEntryRecordSheet: View {
    enum Action { case transcribe, fillManually, delete }

    let record: RawEntryHistoryRecord
    let actionsEnabled: Bool
    let onAction: (Action) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("原文 · " + RawEntryHistoryPresentation.friendlyTimeText(record.createdAt))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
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
                Text(verbatim: record.originalText)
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
        .padding(20)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func run(_ action: Action) {
        onAction(action)
        dismiss()
    }
}
