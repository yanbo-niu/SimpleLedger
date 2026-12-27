import Foundation
import Observation

/// 设置 › 界面（用户 2026-12-27）：经典版是一直以来的首页和历史记录，Beta 版是聊天界面。
/// 两种界面用同一份数据，只换界面。原始值存进手机，只能追加，不能改名。
enum InterfaceStyle: String, CaseIterable {
    case classic
    case beta
}

/// The one shared choice; the root view switches as soon as it changes.
@Observable
final class InterfaceSettings {
    /// Stored on devices; never rename.
    static let key = "interface.style"
    static let shared = InterfaceSettings()

    @ObservationIgnored private let defaults: UserDefaults

    var style: InterfaceStyle {
        didSet { defaults.set(style.rawValue, forKey: Self.key) }
    }

    /// Nothing stored, or a value this version does not know: 经典版.
    init(defaults: UserDefaults = InterfaceSettings.defaultStore) {
        self.defaults = defaults
        style = defaults.string(forKey: Self.key).flatMap(InterfaceStyle.init(rawValue:)) ?? .classic
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-stage-beta-interface") { style = .beta }
        #endif
    }

    static var defaultStore: UserDefaults {
        #if DEBUG
        // Tests and UI-test launches never touch the user's real setting.
        if Stage15TestIsolation.isTestLaunch,
           let defaults = UserDefaults(suiteName: "InterfaceSettings.Tests.\(UUID().uuidString)") {
            return defaults
        }
        #endif
        return .standard
    }
}
