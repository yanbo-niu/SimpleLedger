import SwiftUI

/// 3.0 design 11: the 数据 group above 关于 (CSV export).
struct DataSettingsSection: View {
    var body: some View {
        Section("数据") {
            NavigationLink {
                CSVExportView()
            } label: {
                Text("导出 CSV")
            }
            .accessibilityIdentifier("settingsExportCSV")
        }
    }
}
