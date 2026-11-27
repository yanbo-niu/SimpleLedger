import Foundation
import Testing
@testable import SimpleLedger

/// 2.8 splash: strokes follow real loading, never ahead of it, never backwards,
/// and a full write never takes less than 2.8 seconds (3.0: blank lead-in skipped).
struct SplashPacingTests {
    private let frame: TimeInterval = 1.0 / 120

    /// Advances at 120 Hz and returns the seconds taken until `stop` is true.
    private func run(_ pacer: inout SplashPacer, target: Double, maxSeconds: Double,
                     until stop: (SplashPacer) -> Bool = { _ in false }) -> TimeInterval {
        var time: TimeInterval = 0
        while time < maxSeconds {
            pacer.advance(toward: target, by: frame)
            time += frame
            if stop(pacer) { break }
        }
        return time
    }

    @Test func instantLoadingStillWritesInAboutTwoPointEightSeconds() {
        var pacer = SplashPacer()
        let seconds = run(&pacer, target: 1, maxSeconds: 10) { $0.isFinished }
        #expect(pacer.isFinished)
        #expect(seconds >= 2.75 && seconds <= 2.9, "took \(seconds)s")
    }

    @Test func neverGetsAheadOfLoadingAndHoldsStill() {
        var pacer = SplashPacer()
        _ = run(&pacer, target: 0.4, maxSeconds: 5)
        #expect(pacer.shown <= 0.4)
        #expect(pacer.shown > 0.399)
        let held = pacer.shown
        _ = run(&pacer, target: 0.4, maxSeconds: 5)
        #expect(pacer.shown == held)
        #expect(pacer.velocity == 0)
    }

    @Test func neverGoesBackwards() {
        var pacer = SplashPacer()
        _ = run(&pacer, target: 0.6, maxSeconds: 5)
        let reached = pacer.shown
        _ = run(&pacer, target: 0.2, maxSeconds: 1)
        #expect(pacer.shown == reached)
    }

    @Test func finishesOnlyWhenLoadingIsComplete() {
        var pacer = SplashPacer()
        _ = run(&pacer, target: 0.99, maxSeconds: 10)
        #expect(!pacer.isFinished)
        _ = run(&pacer, target: 1, maxSeconds: 1) { $0.isFinished }
        #expect(pacer.isFinished)
    }

    @Test func speedNeverExceedsTheMinimumDurationPace() {
        var pacer = SplashPacer()
        var previous = 0.0
        var largestStep = 0.0
        _ = run(&pacer, target: 1, maxSeconds: 4) { p in
            largestStep = max(largestStep, p.shown - previous)
            previous = p.shown
            return p.isFinished
        }
        #expect(largestStep <= SplashPacer.maxSpeed * frame + 1e-12)
        // 3.0: strokes per second stay at the 2.8 pace (frames 12–180 in 2.8 s ≈ 0–180 in 3 s).
        let framesPerSecond = SplashPacer.maxSpeed * (WritingGlowView.finalFrame - WritingGlowView.firstStrokeFrame)
        #expect(framesPerSecond < 180 / 2.7)
    }

    @Test func startupProgressReachesOneOnlyAfterEveryStep() {
        let progress = StartupProgress()
        for step in StartupProgress.Step.allCases.dropLast() {
            progress.mark(step)
            #expect(!progress.isComplete)
            #expect(progress.value < 1)
        }
        progress.mark(StartupProgress.Step.allCases.last!)
        #expect(progress.isComplete)
        #expect(progress.value == 1)
    }

    @Test func failedDataCheckIsClearedByASuccessfulRetry() {
        let progress = StartupProgress()
        progress.markFailed()
        #expect(progress.failed)
        progress.mark(.dataChecked)
        #expect(!progress.failed)
    }
}
