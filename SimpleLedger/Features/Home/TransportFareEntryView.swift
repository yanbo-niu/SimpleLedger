import SwiftData
import SwiftUI

/// 3.10「补记交通费」: one day's fare: amount, account and date, or 没坐车.
/// Saves through the same code and checks as a reply in the notification.
struct TransportFareEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let entry: TransportFareEntry
    private let reminder: TransportReminder
    private let container: ModelContainer
    private let groups: [AccountGroupSnapshot]
    private let openedAmount: String
    /// Receives the new record; the chat remembers it.
    private let onRecorded: (UUID) -> Void
    /// The record's ID, so a repeated tap never saves twice.
    @State private var recordID = UUID()
    @State private var amountText: String
    @State private var accountID: UUID?
    @State private var date: Date
    @State private var errorMessage: String?
    @State private var confirmsAnother = false
    @State private var confirmsDiscard = false
    /// What 放弃 continues with.
    @State private var skipsAfterDiscard = false
    @FocusState private var isEditing: Bool

    init(entry: TransportFareEntry, reminder: TransportReminder, container: ModelContainer,
         onRecorded: @escaping (UUID) -> Void = { _ in }) {
        self.onRecorded = onRecorded
        self.entry = entry
        self.reminder = reminder
        self.container = container
        groups = TransportFareAccount.eligible((try? AccountStore.groups(in: container)) ?? [])
        let prefill = reminder.prefill(for: entry, in: container)
        openedAmount = prefill.amountText
        _amountText = State(initialValue: prefill.amountText)
        _accountID = State(initialValue: prefill.accountID)
        _date = State(initialValue: entry.day)
    }

    private var currency: String? {
        groups.first { $0.id == accountID }.flatMap { TransportFareAccount.line(of: $0)?.currency }
    }

    private var day: Date { LedgerTransaction.transactionCalendar.startOfDay(for: date) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("金额") {
                        HStack(spacing: 8) {
                            if let currency { Text(verbatim: currency).foregroundStyle(.secondary) }
                            AmountTextField("0.00", text: $amountText, currency: currency)
                                .multilineTextAlignment(.trailing)
                                .font(.title2.weight(.semibold))
                                .monospacedDigit()
                                .focused($isEditing)
                                .accessibilityLabel("金额（\(currency ?? "")）")
                                .accessibilityIdentifier("transportFareAmount")
                        }
                    }
                    Picker("账户", selection: $accountID) {
                        if accountID == nil { Text("请选择").tag(UUID?.none) }
                        ForEach(groups) { group in
                            Text(verbatim: group.name).tag(UUID?.some(group.id))
                        }
                    }
                    .accessibilityIdentifier("transportFareAccount")
                    dateRow
                } footer: {
                    if groups.isEmpty {
                        Text("还没有可用的账户，请先到“账户”里新建。")
                    } else if openedAmount.isEmpty, !typed.isEmpty {
                        // An unreadable reply stays visible until a fare is saved.
                        Text("通知里填写的内容：\(typed)")
                            .accessibilityIdentifier("transportFareTyped")
                    }
                }
                Section {
                    Button(day == LedgerClock.today ? "今天没坐车" : "那天没坐车") {
                        isEditing = false
                        if amountText.isEmpty { skip() } else { askToDiscard(thenSkip: true) }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("transportFareSkip")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("补记交通费")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        isEditing = false
                        if amountText == openedAmount { dismiss() } else { askToDiscard(thenSkip: false) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save(allowsAnother: false) }
                        .fontWeight(.semibold)
                        .buttonStyle(.glassProminent)
                        .disabled(amountText.isEmpty || currency == nil)
                        .accessibilityIdentifier("transportFareSave")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isEditing = false }
                        .accessibilityIdentifier("keyboardDone")
                }
            }
            .discardConfirmation(isPresented: $confirmsDiscard) {
                if skipsAfterDiscard { skip() } else { dismiss() }
            }
            .alert("当天已有交通费", isPresented: $confirmsAnother) {
                Button("再记一笔") { save(allowsAnother: true) }
                Button("取消", role: .cancel) { }
            } message: {
                Text("保存后，当天会有两笔或更多交通费。")
            }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(amountText != openedAmount)
        .environment(\.calendar, LedgerTransaction.transactionCalendar)
        .environment(\.timeZone, LedgerTransaction.transactionCalendar.timeZone)
    }

    /// At accessibility sizes a compact picker's full date does not fit beside
    /// its label: native wheels under it, as in the ledger's custom range.
    @ViewBuilder
    private var dateRow: some View {
        let picker = DatePicker("日期", selection: $date, in: ...max(LedgerClock.now, entry.day), displayedComponents: .date)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text("日期")
                picker.datePickerStyle(.wheel).labelsHidden()
                    .accessibilityIdentifier("transportFareDate")
            }
        } else {
            picker.accessibilityIdentifier("transportFareDate")
        }
    }

    private var typed: String { entry.typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func askToDiscard(thenSkip: Bool) {
        skipsAfterDiscard = thenSkip
        confirmsDiscard = true
    }

    private func save(allowsAnother: Bool) {
        isEditing = false
        do {
            try TransportFareSaver.save(id: recordID, day: day, text: amountText, accountID: accountID,
                                        allowsAnother: allowsAnother, in: container)
            reminder.entrySaved(entry, savedDay: day)
            onRecorded(recordID)
            dismiss()
        } catch TransportFareError.alreadyRecorded {
            confirmsAnother = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func skip() {
        let day = day
        Task { await reminder.skip(day, in: container) }
        dismiss()
    }
}
