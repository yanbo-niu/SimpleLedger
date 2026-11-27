import Foundation
import Observation

/// 2.8: real launch work reported to the splash screen. Each step adds its
/// weight once; the value only reaches 1 when every step has finished.
@Observable
final class StartupProgress {
    static let shared = StartupProgress()

    enum Step: CaseIterable {
        case appeared, storeOpened, dataChecked, balanceSynced, notificationsRefreshed, transcriptionChecked

        var weight: Double {
            switch self {
            case .appeared: 0.10
            // 3.0: the store opens under the splash (includes the one-time 2.x upgrade).
            case .storeOpened: 0.15
            case .dataChecked: 0.35
            case .balanceSynced: 0.10
            case .notificationsRefreshed: 0.20
            case .transcriptionChecked: 0.10
            }
        }
    }

    private(set) var completed: Set<Step> = []
    /// The data check failed; the splash steps aside for the existing retry screen.
    private(set) var failed = false
    /// The user has left the splash (or it was skipped). Launch prompts wait for this.
    private(set) var hasEntered = false

    var isComplete: Bool { completed.count == Step.allCases.count }

    var value: Double {
        if isComplete { return 1 }
        return min(0.99, completed.reduce(0) { $0 + $1.weight })
    }

    func mark(_ step: Step) {
        completed.insert(step)
        if step == .dataChecked { failed = false }
    }

    func markFailed() { failed = true }

    func enter() { hasEntered = true }
}

/// Paces the written strokes: never ahead of the real loading progress, never
/// backwards, and never faster than a full write in `minimumDuration`.
/// 3.0: 2.8 s over frames 12–180 keeps the 2.8 stroke speed (3 s over 0–180)
/// now that the blank lead-in is skipped.
/// Speed eases in and brakes at a constant rate, so a pause lands smoothly.
struct SplashPacer {
    static let minimumDuration: TimeInterval = 2.8
    /// Time spent speeding up from rest and, separately, braking to rest.
    static let rampDuration: TimeInterval = 0.25
    /// Cruise speed chosen so rest → full write → rest takes exactly `minimumDuration`.
    static let maxSpeed = 1 / (minimumDuration - rampDuration)
    static let acceleration = maxSpeed / rampDuration

    private(set) var shown: Double = 0
    private(set) var velocity: Double = 0

    var isFinished: Bool { shown >= 1 }

    mutating func advance(toward target: Double, by dt: TimeInterval) {
        let dt = min(max(dt, 0), 0.1)
        let limit = min(max(target, 0), 1)
        let gap = limit - shown
        guard gap > 0, dt > 0 else {
            velocity = 0
            return
        }
        // Fastest speed from which we can still stop exactly at the limit.
        let braking = (2 * Self.acceleration * gap).squareRoot()
        let desired = min(Self.maxSpeed, braking)
        velocity = velocity < desired ? min(desired, velocity + Self.acceleration * dt) : desired
        shown = min(limit, shown + velocity * dt)
        if shown >= limit { velocity = 0 }
    }
}
