import Foundation
import Observation

/// 设置 › 界面（用户 2026-12-27）：经典版是一直以来的首页和历史记录，`beta` 是聊天界面。
/// v3.14（用户 2027-01-01）：默认聊天界面，不再叫 Beta 版；经典版留着能用，之后不再更新。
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
    /// Set once the one-time switch to the chat interface has been made (v3.14); never rename.
    static let chatDefaultKey = "interface.chatDefaultApplied"
    /// The last version the classic interface was kept up to date in.
    static let classicFrozenVersion = "3.14"
    static let shared = InterfaceSettings()

    @ObservationIgnored private let defaults: UserDefaults

    var style: InterfaceStyle {
        didSet { defaults.set(style.rawValue, forKey: Self.key) }
    }

    /// Nothing stored, or a value this version does not know: the chat
    /// interface. The first launch of v3.14 or later also moves a stored 经典版
    /// there, once; what is chosen in 设置 after that stays.
    init(defaults: UserDefaults = InterfaceSettings.defaultStore) {
        self.defaults = defaults
        style = defaults.string(forKey: Self.key).flatMap(InterfaceStyle.init(rawValue:)) ?? .beta
        if !defaults.bool(forKey: Self.chatDefaultKey) {
            style = .beta
            defaults.set(InterfaceStyle.beta.rawValue, forKey: Self.key)
            defaults.set(true, forKey: Self.chatDefaultKey)
        }
        #if DEBUG
        // UI tests of the classic interface name none; they all start with "-stage…".
        if Stage15TestIsolation.isTestLaunch, !Stage15TestIsolation.isUnitTestHost,
           !ProcessInfo.processInfo.arguments.contains("-stage-default-interface") { style = .classic }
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
