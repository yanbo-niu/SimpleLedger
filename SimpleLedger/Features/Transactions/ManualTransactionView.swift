import SwiftData
import SwiftUI

struct ManualTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft = ManualTransactionDraft()
    @State private var saver = ManualTransactionSaver()
    @State private var errorMessage: String?
    @FocusState private var isEditing: Bool

    let onSaved: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                        .accessibilityIdentifier("manualDate")

                    Picker("类型", selection: $draft.type) {
                        Text("个人支出").tag(TransactionType.personalExpense)
                        Text("个人收入").tag(TransactionType.personalIncome)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("manualType")

                    LabeledContent("金额（SGD）") {
                        TextField("例如 5.80", text: $draft.amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($isEditing)
                            .accessibilityLabel("金额（SGD）")
                            .accessibilityIdentifier("manualAmount")
                    }

                    Picker("分类", selection: $draft.category) {
                        ForEach(draft.categories, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    .accessibilityIdentifier("manualCategory")

                    TextField("描述（必填）", text: $draft.description)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualDescription")
                }

                Section("可选信息") {
                    TextField("商户或地点", text: $draft.merchantOrLocation)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualMerchant")
                    TextField("备注", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...4)
                        .focused($isEditing)
                        .accessibilityIdentifier("manualNotes")
                }

                Section {
                    Text("交易以新加坡元保存到本机，暂不关联账户。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(saver.isSaving || saver.savedID != nil)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("手动记账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(saver.isSaving || saver.savedID != nil)
                        .accessibilityIdentifier("manualSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                }
            }
            .onChange(of: draft.type) { _, _ in
                if let category = draft.categories.first {
                    draft.category = category
                }
            }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "请检查输入后重试。")
            }
        }
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_SG"))
    }

    private func save() {
        isEditing = false
        do {
            guard try saver.save(draft, in: modelContext.container) != nil else { return }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
