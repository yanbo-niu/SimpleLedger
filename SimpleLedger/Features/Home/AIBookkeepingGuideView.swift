import SwiftUI

/// 3.0: the sheet behind the home page's ⓘ. The text lives in
/// `AIBookkeepingGuide`, next to the AI prompt.
struct AIBookkeepingGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(AIBookkeepingGuide.sections) { section in
                    Section {
                        ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                            Text(point)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 2)
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(AIBookkeepingGuide.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("aiGuideDone")
                }
            }
            .accessibilityIdentifier("aiGuide")
        }
    }
}
