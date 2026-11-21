import SwiftUI

/// 3.0 designs 11 and 13: the 所在地 row at the top of Settings. Tapping it
/// opens a native menu of every location with its default currency; the
/// choice is saved at once and the page stays put.
struct LocationSettingsSection: View {
    @State private var current = LocationSettings().current

    var body: some View {
        Section {
            Menu {
                Picker("所在地", selection: Binding(get: { current }, set: { choose($0) })) {
                    ForEach(LocationTable.all) { location in
                        Button {} label: {
                            Text(location.name)
                            Text("默认 \(location.defaultCurrency)")
                        }
                        .tag(location.code)
                    }
                }
            } label: {
                HStack {
                    // Plain row colours (design 11), not the menu's tint.
                    Text("所在地").foregroundStyle(Color(.label))
                    Spacer()
                    Text(LocationTable.name(current)).foregroundStyle(Color(.secondaryLabel))
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color(.tertiaryLabel))
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("所在地")
            .accessibilityValue(LocationTable.name(current))
            .accessibilityIdentifier("settingsLocation")
        } footer: {
            Text("记账时默认用当地币种，AI 解析出别的币种时以解析结果为准。首页会显示当前所在地。")
        }
        .onAppear { current = LocationSettings().current }
    }

    private func choose(_ code: String) {
        LocationSettings().current = code
        current = code
    }
}
