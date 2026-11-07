import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var recorder = RawEntryRecorder()
    @State private var showsSaveError = false
    @State private var saveErrorMessage = ""
    @State private var showsManualEntry = false
    @State private var hasSavedTransaction = false
    /// Read-only counts matching the history page's "未转录"/"待确认" sections; nil when unavailable.
    @State private var untranscribedCount: Int?
    @State private var pendingCount: Int?
    @FocusState private var isInputFocused: Bool

    /// Room kept below the content so the floating button never covers the history bar.
    private var floatingButtonClearance: CGFloat { floatsManualEntry ? 80 : 0 }

    /// At accessibility text sizes the content outgrows the screen, so a floating
    /// button would cover other controls; it joins the content flow instead.
    private var floatsManualEntry: Bool { !dynamicTypeSize.isAccessibilitySize }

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
                            refreshUntranscribedCount()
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

                    if !floatsManualEntry {
                        HStack {
                            Spacer()
                            manualEntryButton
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
                .frame(maxWidth: .infinity,
                       minHeight: max(0, geometry.size.height - 48 - floatingButtonClearance))
                .padding(24)
                .padding(.bottom, floatingButtonClearance)
            }
            .scrollDismissesKeyboard(.interactively)
            // Pinned right below the navigation toolbar, outside the toolbar capsule.
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    historyButton
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
            }
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottomTrailing) {
            if floatsManualEntry && !isInputFocused {
                manualEntryButton
                    .padding(.trailing, 24)
                    .padding(.bottom, 16)
            }
        }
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
        .onAppear(perform: refreshUntranscribedCount)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshUntranscribedCount() }
        }
    }

    /// Untranscribed plus pending-confirmation entries, shown as a small badge.
    private var outstandingCount: Int {
        (untranscribedCount ?? 0) + (pendingCount ?? 0)
    }

    private var historyAccessibilityValue: String {
        var parts: [String] = []
        if let count = untranscribedCount, count > 0 { parts.append("\(count) 条待转录") }
        if let count = pendingCount, count > 0 { parts.append("\(count) 条待确认") }
        if parts.isEmpty, untranscribedCount != nil { return "没有待处理" }
        return parts.joined(separator: "，")
    }

    private var historyButton: some View {
        NavigationLink(value: AppDestination.history) {
            Label("历史记录", systemImage: AppDestination.history.systemImage)
                .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .overlay(alignment: .topTrailing) {
            if outstandingCount > 0 {
                Text(outstandingCount > 99 ? "99+" : "\(outstandingCount)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Color.red, in: Capsule())
                    .offset(x: 6, y: -6)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("历史记录")
        .accessibilityValue(historyAccessibilityValue)
        .accessibilityIdentifier("homeHistoryButton")
    }

    private var manualEntryButton: some View {
        Button {
            isInputFocused = false
            hasSavedTransaction = false
            showsManualEntry = true
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.title2.weight(.semibold))
                .frame(width: 56, height: 56)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityLabel("手动记账")
        .accessibilityIdentifier("homeManualEntryButton")
    }

    /// Reuses the history reader so the badge always equals the section counts.
    private func refreshUntranscribedCount() {
        do {
            let items = try RawEntryHistoryReader.load(in: modelContext.container)
            untranscribedCount = items.filter { $0.filter == .untranscribed }.count
            pendingCount = items.filter { $0.filter == .pending }.count
        } catch {
            untranscribedCount = nil
            pendingCount = nil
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
