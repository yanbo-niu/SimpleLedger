import SwiftData
import SwiftUI

/// 待补充的消费 (3.14, the chat interface): every purchase whose actual charge
/// is still unknown, of all dates. They are ordinary records of the ledger;
/// this page only keeps old ones within reach.
struct AwaitingChargesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var records: [LedgerTransaction] = []
    // Keeps the fetched models' context alive while they are displayed.
    @State private var readContext: ModelContext?
    @State private var accountNames: [UUID: String] = [:]
    @State private var accountCurrencies: [UUID: String] = [:]
    @State private var loadFailed = false
    @State private var fillingID: UUID?

    var body: some View {
        PageList {
            if loadFailed {
                Section {
                    Text("请重试读取本机保存的记录。")
                    Button("重试", action: load)
                }
            } else if records.isEmpty {
                Section {
                    Text("没有待补充的消费。").foregroundStyle(ChatStyle.note)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("awaitingEmpty")
                }
            }
            let groups = LedgerPresentation.groups(records)
            ForEach(groups) { group in
                Section {
                    ForEach(group.transactions, id: \.id) { record in
                        Button { fillingID = record.id } label: {
                            LedgerRecordRow(record: record, accountNames: accountNames, accountCurrencies: accountCurrencies)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("填写实际扣款")
                        .accessibilityIdentifier("awaitingRow")
                    }
                } header: {
                    BetaSectionTitle(title: LedgerPresentation.dayTitle(group.date))
                } footer: {
                    if group.id == groups.last?.id {
                        Text("点一笔，填上实际扣了多少。填好之前账户余额不变；App 里没有的币种（如 USD）填好后才计入支出。").pageNote()
                    }
                }
            }
        }
        .navigationTitle("待补充的消费")
        .innerTitleMode()
        .onAppear(perform: load)
        .chargeEditor(for: $fillingID, onDismiss: load)
    }

    private func load() {
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        do {
            records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).filter(\.isAwaitingCharge)
            accountNames = (try? AccountStore.names(in: modelContext.container)) ?? [:]
            accountCurrencies = (try? AccountStore.currencies(in: modelContext.container)) ?? [:]
            readContext = context
            loadFailed = false
        } catch { loadFailed = true }
    }
}

extension View {
    /// Opens the edit page of a 待补充 record, where its actual charge is filled in.
    func chargeEditor(for id: Binding<UUID?>, onDismiss: @escaping () -> Void) -> some View {
        modifier(ChargeEditor(id: id, onDismiss: onDismiss))
    }
}

private struct ChargeEditor: ViewModifier {
    @Binding var id: UUID?
    let onDismiss: () -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var editing: Editing?
    @State private var errorMessage: String?

    private struct Editing: Identifiable {
        let id: UUID
        let draft: ManualTransactionDraft
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: id) { _, new in
                guard let new else { return }
                id = nil
                do {
                    editing = Editing(id: new, draft: try LedgerReader.loadDraft(id: new, in: modelContext.container))
                } catch { errorMessage = error.localizedDescription }
            }
            .sheet(item: $editing, onDismiss: onDismiss) { item in
                ManualTransactionView(transactionID: item.id, draft: item.draft) { }
            }
            .alert("无法打开", isPresented: Binding(get: { errorMessage != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(verbatim: errorMessage ?? "") }
    }
}

/// The way to them from the ledger; nothing when none are waiting.
struct AwaitingChargesEntryRow: View {
    let count: Int

    var body: some View {
        if count > 0 {
            NavigationLink { AwaitingChargesView() } label: {
                HStack {
                    Text("待补充的消费")
                    Spacer()
                    Text("\(count) 笔").foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("awaitingEntry")
        }
    }
}
