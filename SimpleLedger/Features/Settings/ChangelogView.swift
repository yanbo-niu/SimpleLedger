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
    private let entries: [ChangelogEntry]
    @Environment(\.isBeta) private var isBeta
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// Only the newest version is open at first.
    @State private var openVersions: Set<String>

    init(entries: [ChangelogEntry] = ChangelogData.entries) {
        self.entries = entries
        _openVersions = State(initialValue: Set(entries.prefix(1).map(\.version)))
    }

    var body: some View {
        if isBeta { betaList } else { classicList }
    }

    /// One row per version: number, date and an arrow; its notes open under it.
    private var betaList: some View {
        PageList {
            ForEach(entries) { entry in
                let isOpen = openVersions.contains(entry.version)
                Button { toggle(entry.version) } label: { header(entry, isOpen: isOpen) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(isOpen ? "已展开" : "已折叠")
                    .accessibilityIdentifier("changelogVersion-\(entry.version)")
                if isOpen {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(entry.notes, id: \.self) { note in
                            Text(verbatim: note).chatFont(16).lineSpacing(4).foregroundStyle(ChatStyle.text)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowSeparator(.hidden)
                    .betaRowSpacing(top: 0, bottom: 18)
                    .accessibilityIdentifier("changelogNotes-\(entry.version)")
                }
            }
        }
        .navigationTitle("更新日志")
        .innerTitleMode()
    }

    private func header(_ entry: ChangelogEntry, isOpen: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return HStack(spacing: 12) {
            layout {
                Text(verbatim: "v" + entry.version).chatFont(18, .semibold).foregroundStyle(ChatStyle.text)
                if entry.version == AppVersion.current {
                    Text("当前版本").chatFont(13).foregroundStyle(ChatStyle.note)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(verbatim: Self.dayText(entry.date, pattern: "yyyy年M月d日"))
                    .chatFont(15).foregroundStyle(ChatStyle.note)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(ChatStyle.note)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }

    private func toggle(_ version: String) {
        withAnimation(reducesMotion ? nil : .snappy) {
            if openVersions.remove(version) == nil { openVersions.insert(version) }
        }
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
    static func dayText(_ text: String, pattern: String = "M月d日") -> String {
        let parts = text.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = LedgerTransaction.transactionCalendar.date(
                from: DateComponents(year: year, month: month, day: day)) else { return text }
        return AppDateFormat.string(date, pattern)
    }
}
