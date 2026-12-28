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
    @Environment(\.isBeta) private var isBeta

    var body: some View {
        if isBeta { betaList } else { classicList }
    }

    /// Screen 68: version on the left, date on the right, the words under them.
    private var betaList: some View {
        PageList {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: entry.version).chatFont(19, .semibold)
                            .accessibilityIdentifier("changelogVersion-\(entry.version)")
                        Spacer(minLength: 8)
                        Text(verbatim: ((entry.version == AppVersion.current ? [String(localized: "当前版本")] : [])
                            + [Self.dayText(entry.date)]).joined(separator: AppText.comma))
                            .chatFont(15).foregroundStyle(ChatStyle.note)
                    }
                    ForEach(entry.notes, id: \.self) { Text($0).chatFont(17).foregroundStyle(ChatStyle.text) }
                }
                .betaRowSpacing(top: 16, bottom: 16)
            }
        }
        .navigationTitle("更新日志")
        .innerTitleMode()
    }

    private var classicList: some View {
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

    /// "2026-11-12" → "11月12日" (English: "12 Nov"); unknown formats are shown as written.
    static func dayText(_ text: String) -> String {
        let parts = text.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = LedgerTransaction.transactionCalendar.date(
                from: DateComponents(year: year, month: month, day: day)) else { return text }
        return AppDateFormat.string(date, "M月d日")
    }
}
