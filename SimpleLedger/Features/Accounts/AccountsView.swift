import SwiftData
import SwiftUI

struct AccountsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var accounts: [AccountSnapshot] = []
    @State private var loadFailed = false
    @State private var editing: AccountSnapshot?
    @State private var adding = false

    var body: some View {
        Group {
            if loadFailed {
                ContentUnavailableView {
                    Label("无法读取账户", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请重试读取本机保存的账户。")
                } actions: {
                    Button("重试", action: load)
                }
            } else if accounts.isEmpty {
                ContentUnavailableView("还没有 SGD 账户", systemImage: "creditcard",
                    description: Text("添加银行卡、现金或交通卡，记录初始余额。"))
            } else {
                List {
                    Section {
                        ForEach(accounts) { account in
                            Button {
                                editing = account
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: account.draft.name)
                                        .font(.body)
                                    Text(account.draft.type.displayName)
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("初始余额 SGD \(account.draft.initialBalanceText)")
                                        .font(.subheadline).monospacedDigit()
                                }
                                .padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("accountRow-\(account.id)")
                            .accessibilityHint("编辑账户名称、类型、别名或初始余额")
                        }
                    } footer: {
                        Text("仅管理 SGD 账户。此处显示初始余额，当前余额尚未计算。")
                    }
                }
                .accessibilityIdentifier("accountList")
            }
        }
        .navigationTitle("账户")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("添加账户", systemImage: "plus") }
                    .accessibilityIdentifier("accountAdd")
            }
        }
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in if phase == .active { load() } }
        .sheet(isPresented: $adding, onDismiss: load) { AccountEditorView() }
        .sheet(item: $editing, onDismiss: load) { account in
            AccountEditorView(account: account)
        }
    }

    private func load() {
        do {
            accounts = try AccountStore.load(in: modelContext.container)
            loadFailed = false
        } catch { loadFailed = true }
    }
}
