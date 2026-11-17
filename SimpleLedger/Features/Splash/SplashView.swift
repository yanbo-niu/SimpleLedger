import SwiftUI

/// 2.8: launch screen. The strokes follow real loading progress; once loading is
/// complete a tap enters the app at once (even mid-stroke). Before that taps do nothing.
struct SplashView: View {
    let progress: Double
    let isLoaded: Bool
    let onEnter: () -> Void

    var body: some View {
        ZStack {
            SplashBackground()
            WritingAnimationView(target: progress)
                .aspectRatio(WritingGlowView.canvasAspectRatio, contentMode: .fit)
                .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.78, 460) }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            if isLoaded { onEnter() }
        }
        .statusBarHidden()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("简记")
        .accessibilityValue(isLoaded ? "已就绪" : "正在加载")
        .accessibilityHint(isLoaded ? "轻点进入" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("splashScreen")
    }
}

private struct SplashBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let radius = max(proxy.size.width, proxy.size.height) * 0.6
            ZStack {
                Color.black
                RadialGradient(
                    colors: [Color(red: 0.16, green: 0.40, blue: 1).opacity(0.42), .clear],
                    center: UnitPoint(x: 0.18, y: 0.22), startRadius: 0, endRadius: radius
                )
                RadialGradient(
                    colors: [Color(red: 0.52, green: 0.30, blue: 1).opacity(0.36), .clear],
                    center: UnitPoint(x: 0.85, y: 0.80), startRadius: 0, endRadius: radius
                )
            }
        }
    }
}

/// Root of the window: the app loads underneath while the splash covers it.
struct AppRootView: View {
    @State private var startup = StartupProgress.shared
    @State private var showsSplash = !SplashLaunchOption.skipsSplash
    @State private var enterTick = 0

    var body: some View {
        ZStack {
            FinancialStartupView()
            if showsSplash {
                SplashView(progress: startup.value, isLoaded: startup.isComplete, onEnter: enter)
                    .transition(.identity)
                    .zIndex(1)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: enterTick)
        .onAppear {
            startup.mark(.appeared)
            if !showsSplash { startup.enter() }
        }
        .onChange(of: startup.failed) { _, failed in
            // A failed data check never completes loading; show the retry screen instead.
            if failed { leaveSplash() }
        }
    }

    private func enter() {
        enterTick += 1
        leaveSplash()
    }

    private func leaveSplash() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showsSplash = false }
        startup.enter()
    }
}

enum SplashLaunchOption {
    /// UI tests that exercise the home screen skip the splash; release builds always show it.
    static var skipsSplash: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-skip-splash")
        #else
        false
        #endif
    }
}
