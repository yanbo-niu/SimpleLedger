import SwiftUI

/// 新建和编辑账户 in Beta 版 (screen 61). Fields, rules and confirmations are
/// those of the classic page; only the arrangement differs.
extension AccountEditorView {
    @ViewBuilder
    var betaSections: some View {
        Section {
            TextField(draft.type == .cash ? SGDAccountType.cash.localizedName : String(localized: "账户名称"), text: $draft.name)
                .chatFont(30, .semibold)
                .focused($focused)
                .accessibilityLabel(draft.type == .cash ? "账户名称（选填）" : "账户名称（必填）")
                .accessibilityIdentifier("accountName")
                .listRowSeparator(.hidden)
            ChatFlow {
                ForEach(SGDAccountType.allCases, id: \.self) { type in
                    ChatChip(title: type.localizedName, isOn: draft.type == type) {
                        do { try draft.setType(type) } catch { typeMessage = error.localizedDescription }
                    }
                    .accessibilityIdentifier("accountType-\(type.rawValue)")
                }
            }
            .listRowSeparator(.hidden)
        }
        if draft.showsPrimary { betaPrimary }
        betaBalances
        betaAliases
        if group != nil {
            Section {
                Button("删除账户", role: .destructive) { focused = false; confirmsDelete = true }
                    .foregroundStyle(ChatStyle.danger)
                    .accessibilityIdentifier("accountDelete")
            } footer: {
                Text("删除后，账户里各币种的余额不再计入，也不能恢复；以前的交易仍会保留并显示账户名。").pageNote()
            }
        }
    }

    private var betaPrimary: some View {
        Section {
            let name = "\(CurrencyTable.localizedName(draft.primaryCurrency)) \(draft.primaryCurrency)"
            LabeledContent(primaryTitle) {
                if draft.canPickPrimary {
                    Menu {
                        ForEach(CurrencyTable.all) { currency in
                            Button("\(currency.localizedName) \(currency.code)") { draft.setPrimary(currency.code) }
                        }
                    } label: {
                        Text(verbatim: name).foregroundStyle(ChatStyle.link)
                    }
                    .accessibilityIdentifier("accountPrimaryCurrency")
                } else {
                    Text(verbatim: name).accessibilityIdentifier("accountPrimaryCurrency")
                }
            }
        } footer: {
            Text(draft.type.hasPrimaryCurrency
                 ? "建好以后不能改。这张卡付外币时，实际扣款按它来填。"
                 : "建好以后不能改。这类账户只有这一个币种。").pageNote()
        }
    }

    private var betaBalances: some View {
        Section {
            ForEach(draft.lines) { betaLine($0) }
            if !draft.availableCurrencies.isEmpty {
                Menu {
                    ForEach(draft.availableCurrencies) { currency in
                        Button("\(currency.localizedName) \(currency.code)") { draft.addLine(currency.code) }
                    }
                } label: {
                    Text("添加币种").foregroundStyle(ChatStyle.link)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("accountAddCurrency")
            }
        } header: {
            // The editor changes the opening amount, never today's balance.
            Text(group == nil ? "现在有多少钱" : "刚建账户时有多少钱")
        } footer: {
            if draft.lines.count > 1 { Text("加错的币种，左滑可以删掉。").pageNote() }
        }
    }

    private func betaLine(_ line: AccountLineDraft) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(CurrencyTable.localizedName(line.currency)) \(line.currency)")
                if draft.type.hasPrimaryCurrency, draft.isPrimaryLine(line) {
                    Text(String(localized: "badge.primary", defaultValue: "主币种")).chatFont(14).foregroundStyle(ChatStyle.note)
                }
            }
            Spacer(minLength: 8)
            AmountTextField("0.00", text: balanceBinding(line), currency: line.currency, allowsSign: true)
                .multilineTextAlignment(.trailing)
                .chatFont(20, .medium).monospacedDigit()
                .focused($focused)
                .focused($focusedLine, equals: line.id)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { amountFrames.bottom[line.id] = $0 }
                .accessibilityLabel("\(CurrencyTable.localizedName(line.currency))初始余额")
                .accessibilityIdentifier(line.id == draft.lines.first?.id
                                         ? "accountInitialBalance" : "accountInitialBalance-\(line.currency)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !draft.type.isSingleCurrency && !draft.isPrimaryLine(line) && draft.lines.count > 1 {
                Button(role: .destructive) { draft.removeLine(line.id) } label: { Label("删除", systemImage: "trash") }
                    .tint(.red)
                    .accessibilityIdentifier("accountRemoveCurrency-\(line.currency)")
            }
        }
    }

    private var betaAliases: some View {
        Section {
            ForEach(draft.aliases.indices, id: \.self) { index in
                HStack {
                    TextField("比如 工资卡", text: Binding(
                        get: { draft.aliases.indices.contains(index) ? draft.aliases[index] : "" },
                        set: { value in
                            if draft.aliases.indices.contains(index) { draft.aliases[index] = value }
                        }
                    ), axis: .vertical)
                    .focused($focused)
                    .accessibilityIdentifier("accountAlias\(index)")
                    Button("移除别名 \(index + 1)", systemImage: "minus.circle") {
                        if draft.aliases.indices.contains(index) { draft.aliases.remove(at: index) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(ChatStyle.note)
                }
            }
            Button("添加叫法") { draft.aliases.append("") }
                .foregroundStyle(ChatStyle.link)
                .accessibilityIdentifier("accountAliasAdd")
        } header: {
            Text("别的叫法")
        } footer: {
            Text("你说这些名字时，也会认出是这个账户。").pageNote()
        }
    }
}
