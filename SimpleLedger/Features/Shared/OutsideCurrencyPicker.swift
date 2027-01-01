import SwiftUI

/// 3.15: a purchase priced in a currency the app does not keep (USD, AUD…).
struct OutsideCurrencyPicker: View {
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var found: [OutsideCurrency] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return OutsideCurrencyTable.all }
        return OutsideCurrencyTable.all.filter { currency in
            currency.words.contains { $0.localizedStandardContains(text) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(found) { currency in
                        Button {
                            choose(currency.code)
                            dismiss()
                        } label: {
                            HStack {
                                Text(verbatim: currency.localizedName).foregroundStyle(ChatStyle.text)
                                Spacer(minLength: 12)
                                Text(verbatim: currency.code).foregroundStyle(ChatStyle.note)
                            }
                            .chatFont(17)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("outsideCurrency-\(currency.code)")
                    }
                } footer: {
                    Text("只用来记原价，不会有这个币种的余额或合计。统计按实际扣款的币种和金额算。").chatFont(13).foregroundStyle(ChatStyle.note)
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "名称或代码")
            .navigationTitle("其他币种")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.betaPlain() }
            }
        }
    }
}
