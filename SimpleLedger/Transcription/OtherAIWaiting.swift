import Foundation

/// 3.1「其他 AI」：轻点按钮后的 30 分钟里，App 每次回到前台、剪贴板换过内容时读一次。
/// 只记两件事：截止时间、上次看过的剪贴板计数（`UIPasteboard.changeCount`），
/// 存在 UserDefaults，所以在别的 App 里聊久了、简记被系统关掉再打开，仍在等待。
/// 30 分钟外绝不读剪贴板。
struct OtherAIWaiting {
    /// Stored on devices; never rename (登记在 AGENTS 第四节).
    static let key = "otherAI.waiting"
    static let window: TimeInterval = 30 * 60

    let defaults: UserDefaults

    init(defaults: UserDefaults = LocationSettings.defaultStore) {
        self.defaults = defaults
    }

    private var stored: (until: Date, seen: Int)? {
        guard let value = defaults.dictionary(forKey: Self.key),
              let until = value["until"] as? Double, let seen = value["seen"] as? Int else { return nil }
        return (Date(timeIntervalSinceReferenceDate: until), seen)
    }

    private func store(until: Date, seen: Int) {
        defaults.set(["until": until.timeIntervalSinceReferenceDate, "seen": seen], forKey: Self.key)
    }

    /// Called right after the prompt was copied: the prompt itself is "seen".
    func start(changeCount: Int, now: Date = .now) {
        store(until: now.addingTimeInterval(Self.window), seen: changeCount)
    }

    func end() {
        defaults.removeObject(forKey: Self.key)
    }

    func isWaiting(now: Date = .now) -> Bool {
        guard let stored else { return false }
        if stored.until <= now {
            end()
            return false
        }
        return true
    }

    /// True once for each clipboard change inside the window; the change is
    /// then remembered, so the same content is never read twice.
    func claim(changeCount: Int, now: Date = .now) -> Bool {
        guard isWaiting(now: now), let stored, stored.seen != changeCount else { return false }
        store(until: stored.until, seen: changeCount)
        return true
    }
}
