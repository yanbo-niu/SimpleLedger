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
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.version)
                            .font(.title3.bold())
                            .accessibilityIdentifier("changelogVersion-\(entry.version)")
                        if entry.version == AppVersion.current {
                            Text("当前")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tint)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        Spacer()
                        Text(Self.dayText(entry.date))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if entry.notes.count == 1 {
                        Text(entry.notes[0])
                    } else {
                        ForEach(entry.notes, id: \.self) { note in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•")
                                Text(note)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .listSectionSpacing(12)
        .navigationTitle("更新日志")
        .navigationBarTitleDisplayMode(.large)
    }

    /// "2026-11-12" → "11月12日"; unknown formats are shown as written.
    static func dayText(_ text: String) -> String {
        let parts = text.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) else { return text }
        return String(localized: "\(month)月\(day)日")
    }
}
