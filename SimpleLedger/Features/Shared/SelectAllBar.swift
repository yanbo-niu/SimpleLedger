import SwiftUI

/// Shared "已选 X / 共 N" row with a 全选 / 取消全选 toggle for every list in selection mode.
/// `selectableIDs` must be exactly the rows the current visible list allows the user to tick.
struct SelectAllBar: View {
    @Binding var selectedIDs: Set<UUID>
    let selectableIDs: Set<UUID>
    /// What is being counted; each style is one whole sentence for translation.
    var style: SelectAllCountStyle = .records
    var isDisabled = false
    var countIdentifier = "selectAllCount"

    private var isAllSelected: Bool {
        SelectAllLogic.isAllSelected(selectedIDs: selectedIDs, selectableIDs: selectableIDs)
    }

    private var canToggle: Bool { !isDisabled && !selectableIDs.isEmpty }

    var body: some View {
        HStack {
            Text(style.text(selected: selectedIDs.count, total: selectableIDs.count))
                .monospacedDigit()
                .accessibilityIdentifier(countIdentifier)
            Spacer()
            Button(isAllSelected ? "取消全选" : "全选") {
                selectedIDs = SelectAllLogic.toggled(selectedIDs: selectedIDs, selectableIDs: selectableIDs)
            }
            .font(.footnote)
            // The parent row is styled secondary; keep the button tinted unless it is unavailable.
            .foregroundStyle(canToggle ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .disabled(!canToggle)
            .accessibilityIdentifier("selectAllToggle")
        }
    }
}

/// "已选 X / 共 N 条", "… 笔", "… 笔可选".
enum SelectAllCountStyle {
    case records, transactions, selectableTransactions

    func text(selected: Int, total: Int) -> String {
        switch self {
        case .records: String(localized: "已选 \(selected) / 共 \(total) 条")
        case .transactions: String(localized: "已选 \(selected) / 共 \(total) 笔")
        case .selectableTransactions: String(localized: "已选 \(selected) / 共 \(total) 笔可选")
        }
    }
}

enum SelectAllLogic {
    static func isAllSelected(selectedIDs: Set<UUID>, selectableIDs: Set<UUID>) -> Bool {
        !selectableIDs.isEmpty && selectableIDs.isSubset(of: selectedIDs)
    }

    /// One assignment for the whole set, so large lists refresh once.
    static func toggled(selectedIDs: Set<UUID>, selectableIDs: Set<UUID>) -> Set<UUID> {
        isAllSelected(selectedIDs: selectedIDs, selectableIDs: selectableIDs) ? [] : selectableIDs
    }
}
