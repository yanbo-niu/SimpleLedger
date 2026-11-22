import SwiftUI

/// 3.0: the one amount input: the system decimal pad plus `AmountInputFilter`.
/// The text is cleaned right after each change (typing or pasting), so a
/// dropped character also disappears from the screen; cleaning inside the
/// binding's setter would not redraw the field. The pad has no return key;
/// each page keeps its keyboard-toolbar "完成" button. Style it like a `TextField`.
struct AmountTextField: View {
    private let placeholder: String
    private let prompt: Text?
    @Binding private var text: String
    private let decimals: Int
    private let allowsSign: Bool

    /// `currency` sets the decimals (from CurrencyTable, at most two);
    /// signed fields keep one leading "+"/"-".
    init(_ placeholder: String, text: Binding<String>, prompt: Text? = nil,
         currency: String? = nil, allowsSign: Bool = false) {
        self.placeholder = placeholder
        self.prompt = prompt
        _text = text
        decimals = currency.map { CurrencyTable.decimals($0) } ?? 2
        self.allowsSign = allowsSign
    }

    var body: some View {
        TextField(placeholder, text: $text, prompt: prompt)
            .keyboardType(.decimalPad)
            .onChange(of: text) { _, value in
                let clean = AmountInputFilter.sanitize(value, decimals: decimals, allowsSign: allowsSign)
                if clean != value { text = clean }
            }
    }
}
