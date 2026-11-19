import Foundation

/// The user's current location (所在地), one code from LocationTable. It only
/// decides the default currency when the user does not say one; it is stored
/// with every new record. 3.0: the setting row arrives with the settings page;
/// until then it stays Singapore.
struct LocationSettings {
    /// Stored on devices; never rename.
    static let key = "location.current"

    let defaults: UserDefaults

    init(defaults: UserDefaults = Self.defaultStore) {
        self.defaults = defaults
    }

    var current: String {
        get {
            let stored = defaults.string(forKey: Self.key)
            return stored.flatMap { LocationTable.location($0)?.code } ?? LocationTable.legacyCode
        }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }

    var defaultCurrency: String {
        LocationTable.location(current)?.defaultCurrency ?? CurrencyTable.legacyCode
    }

    static var defaultStore: UserDefaults {
        #if DEBUG
        // Tests and UI-test launches never touch the user's real setting.
        if Stage15TestIsolation.isTestLaunch,
           let defaults = UserDefaults(suiteName: "LocationSettings.Tests.\(testProcessID)") {
            return defaults
        }
        #endif
        return .standard
    }

    #if DEBUG
    private static let testProcessID = UUID().uuidString
    #endif
}
