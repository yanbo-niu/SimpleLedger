import SwiftUI

struct DestinationPlaceholderView: View {
    let destination: AppDestination

    var body: some View {
        ContentUnavailableView(
            destination.rawValue,
            systemImage: destination.systemImage,
            description: Text("\(destination.rawValue)功能将在后续阶段开放。")
        )
        .navigationTitle(destination.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}
