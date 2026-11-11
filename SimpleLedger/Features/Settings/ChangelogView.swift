import SwiftUI

/// "关于" section at the bottom of Settings: current version and the update log entry.
struct AboutSettingsSection: View {
    var body: some View {
        Section("关于") {
            LabeledContent("版本", value: AppVersion.current)
                .accessibilityIdentifier("appVersion")
            NavigationLink("更新日志") {
                ChangelogView()
            }
            .accessibilityIdentifier("changelogLink")
        }
    }
}

struct ChangelogView: View {
    var entries: [ChangelogEntry] = ChangelogData.entries

    var body: some View {
        List(entries) { entry in
            Section {
                ForEach(entry.notes, id: \.self) { note in
                    Text(note)
                        .font(.subheadline)
                }
            } header: {
                HStack {
                    Text("版本 \(entry.version)")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(entry.date)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("changelogVersion-\(entry.version)")
            }
        }
        .navigationTitle("更新日志")
        .navigationBarTitleDisplayMode(.inline)
    }
}
