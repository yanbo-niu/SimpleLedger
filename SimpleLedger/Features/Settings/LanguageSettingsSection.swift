import SwiftUI
import UIKit

/// 英文本地化（用户要求）：the 语言 / Language row. The app follows the system
/// language; tapping opens this app's page in the Settings app, where iOS
/// offers a per-app language. There is no in-app language switch.
struct LanguageSettingsSection: View {
    var body: some View {
        Section {
            LanguageSettingsRow()
        } footer: {
            Text("默认跟随 iPhone 的语言。轻点后在系统设置里可以单独为本 App 选择语言。")
        }
    }
}

struct LanguageSettingsRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(verbatim: currentLanguageName)
                    Image(systemName: "arrow.up.forward.app")
                        .font(.footnote)
                }
            } label: {
                Text(verbatim: "语言 / Language")
                    .foregroundStyle(.primary)
            }
        }
        .accessibilityIdentifier("settingsLanguage")
    }

    /// The language the app is showing, named in that language ("简体中文", "English").
    private var currentLanguageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        return Locale(identifier: code).localizedString(forIdentifier: code) ?? code
    }
}
