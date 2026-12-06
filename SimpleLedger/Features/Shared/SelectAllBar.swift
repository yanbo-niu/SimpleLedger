import SwiftUI

/// Shared "已选 X / 共 N" row with a 全选 / 取消全选 toggle for every list in selection mode.
/// `selectableIDs` must be exactly the rows the current visible list allows the user to tick.
struct SelectAllBar: View {
    @Binding var selectedIDs: Set<UUID>
    let selectableIDs: Set<UUID>
    var unit = String(localized: "条")
    var totalSuffix = ""
    var isDisabled = false
    var countIdentifier = "selectAllCount"

    private var isAllSelected: Bool {
        SelectAllLogic.isAllSelected(selectedIDs: selectedIDs, selectableIDs: selectableIDs)
    }

    private var canToggle: Bool { !isDisabled && !selectableIDs.isEmpty }

    var body: some View {
        HStack {
            Text("已选 \(selectedIDs.count) / 共 \(selectableIDs.count) \(unit)\(totalSuffix)")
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

enum SelectAllLogic {
    static func isAllSelected(selectedIDs: Set<UUID>, selectableIDs: Set<UUID>) -> Bool {
        !selectableIDs.isEmpty && selectableIDs.isSubset(of: selectedIDs)
    }

    /// One assignment for the whole set, so large lists refresh once.
    static func toggled(selectedIDs: Set<UUID>, selectableIDs: Set<UUID>) -> Set<UUID> {
        isAllSelected(selectedIDs: selectedIDs, selectableIDs: selectableIDs) ? [] : selectableIDs
    }
}
