import SwiftUI

/// 3.0 design 11: the 数据 group above 关于 (CSV export, and import from stage 6).
struct DataSettingsSection: View {
    var body: some View {
        Section("数据") {
            NavigationLink {
                BackupView()
            } label: {
                Text("备份和恢复")
            }
            .accessibilityIdentifier("settingsBackup")
            NavigationLink {
                CSVExportView()
            } label: {
                Text("导出 CSV")
            }
            .accessibilityIdentifier("settingsExportCSV")
            NavigationLink {
                ImportView()
            } label: {
                Text("导入 CSV")
            }
            .accessibilityIdentifier("settingsImportCSV")
        }
    }
}
