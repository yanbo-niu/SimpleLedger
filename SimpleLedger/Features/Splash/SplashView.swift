import SwiftData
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

/// 3.0: the 2.8 gradient, rendered once into `SplashBackground` so the system
/// launch screen (LaunchScreen.storyboard) shows exactly the same picture.
private struct SplashBackground: View {
    var body: some View {
        Color.black
            .overlay {
                Image("SplashBackground")
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }
}

/// Root of the window: the splash is the first thing drawn; the store opens
/// (3.0) after its first frame is on screen and the app loads underneath.
struct AppRootView<Content: View>: View {
    let open: @MainActor () throws -> ModelContainer
    @ViewBuilder let content: (ModelContainer) -> Content

    @State private var startup = StartupProgress.shared
    @State private var store = StoreLoader.shared
    @State private var showsSplash = !SplashLaunchOption.skipsSplash
    @State private var enterTick = 0

    var body: some View {
        ZStack {
            switch store.state {
            case .ready(let container): content(container)
            case .failed(let error):
                StoreUnavailableView(upgradeFailed: (error as? StoreUpgradeError) == .verificationFailed)
            case .loading: Color(uiColor: .systemBackground).ignoresSafeArea()
            }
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
        .task {
            if showsSplash {
                // The splash frame is drawn and handed to the screen first, then
                // the first stroke gets a moment to start before the main thread
                // gets busy (strokes still never pass the real progress).
                await FrameClock.nextFrames(2)
                try? await Task.sleep(for: .milliseconds(150))
            }
            store.load(open)
            if case .ready = store.state { startup.mark(.storeOpened) }
        }
        .onChange(of: startup.failed) { _, failed in
            // A failed data check never completes loading; show the retry screen instead.
            if failed { leaveSplash() }
        }
        .onChange(of: store.isFailed) { _, failed in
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
