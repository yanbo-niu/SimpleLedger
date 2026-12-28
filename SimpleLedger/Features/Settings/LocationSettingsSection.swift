import SwiftUI

/// The 所在地 row at the top of Settings. 3.0 内部调整（2026-11-22，用户要求）：
/// a native menu picker — the current place and chevron.up.chevron.down on the
/// right, the menu pops up in place and the choice is saved at once. The
/// places come from `LocationTable`.
struct LocationSettingsSection: View {
    var body: some View {
        Section {
            LocationSettingsRow()
        } footer: {
            Text("记账时默认用当地币种，AI 解析出别的币种时以解析结果为准。首页会显示当前所在地。")
        }
    }
}

struct LocationSettingsRow: View {
    @State private var current = LocationSettings().current

    var body: some View {
        Picker("所在地", selection: Binding(get: { current }, set: { choose($0) })) {
            ForEach(LocationTable.all) { location in
                Text(location.localizedName).tag(location.code)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("settingsLocation")
        .onAppear { current = LocationSettings().current }
    }

    private func choose(_ code: String) {
        LocationSettings().current = code
        current = code
    }
}
