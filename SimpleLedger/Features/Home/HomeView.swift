import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = RawEntryRecorder()
    @State private var showsSaveError = false
    @State private var saveErrorMessage = ""
    @State private var showsManualEntry = false
    @State private var showsSavedRecords = false
    @State private var hasSavedTransaction = false
    @FocusState private var isInputFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("今天想记什么？")
                            .font(.title2.bold())
                        Text("用一句话，记下日常收支。")
                            .foregroundStyle(.secondary)
                    }

                    TextField(
                        "例如：今天中午吃蛋包饭花了5块8",
                        text: $recorder.input,
                        axis: .vertical
                    )
                    .lineLimit(6...10)
                    .textFieldStyle(.plain)
                    .padding(20)
                    .background(.background, in: RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
                    .focused($isInputFocused)
                    .accessibilityLabel("记录内容")
                    .accessibilityIdentifier("transactionInput")

                    VStack(spacing: 12) {
                        Button {
                            isInputFocused = false
                            hasSavedTransaction = false
                            do {
                                _ = try recorder.save(in: modelContext.container)
                            } catch {
                                saveErrorMessage = error.localizedDescription
                                showsSaveError = true
                            }
                        } label: {
                            Text("保存记录")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!recorder.canSave)
                        .accessibilityIdentifier("rawEntrySave")

                        Text("仅保存原文，不会自动入账。离线也可记录。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        if recorder.hasSavedEntry {
                            Label("原文已保存到本机，尚未入账。", systemImage: "checkmark.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("rawEntrySaveSuccess")
                        }
                    }

                    HStack {
                        Button("手动记账", systemImage: "square.and.pencil") {
                            isInputFocused = false
                            hasSavedTransaction = false
                            showsManualEntry = true
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        Button("已保存记录") {
                            isInputFocused = false
                            showsSavedRecords = true
                        }
                    }

                    if hasSavedTransaction {
                        Label("已保存到本机。", systemImage: "checkmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("manualSaveSuccess")
                    }
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 48))
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(.systemGroupedBackground))
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    isInputFocused = false
                }
            }
        }
        .alert("无法保存", isPresented: $showsSaveError) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(saveErrorMessage)
        }
        .sheet(isPresented: $showsManualEntry) {
            ManualTransactionView {
                hasSavedTransaction = true
            }
        }
        .sheet(isPresented: $showsSavedRecords) {
            SavedTransactionsView()
        }
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .navigationTitle("简记")
    }
    .modelContainer(for: [Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                          PendingCandidateGroup.self, PendingTransactionCandidate.self], inMemory: true)
}
