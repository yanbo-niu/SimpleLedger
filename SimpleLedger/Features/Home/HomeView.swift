import SwiftUI

struct HomeView: View {
    @State private var input = ""
    @State private var showsProcessingNotice = false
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
                        text: $input,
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
                    .accessibilityLabel("记账内容")
                    .accessibilityIdentifier("transactionInput")

                    VStack(spacing: 12) {
                        Button {
                            isInputFocused = false
                            showsProcessingNotice = true
                        } label: {
                            Text("记一笔")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Text("记账功能将在后续阶段开放")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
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
        .alert("记账功能尚未开放", isPresented: $showsProcessingNotice) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text("交易处理将在后续阶段加入，本次输入尚未保存。")
        }
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .navigationTitle("简记")
    }
}
