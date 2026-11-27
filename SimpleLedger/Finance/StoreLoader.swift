import SwiftData
import SwiftUI

/// 3.0 launch: the store is opened (and, once, upgraded) after the splash's
/// first frame is on screen, so the waiting happens under the writing animation
/// instead of on the black system launch screen. Opening stays on the main
/// thread because the models are main-actor isolated.
@MainActor @Observable
final class StoreLoader {
    static let shared = StoreLoader()

    enum State {
        case loading
        case ready(ModelContainer)
        case failed(Error)
    }

    private(set) var state: State = .loading
    /// Work that needs the container (results delivered by the background
    /// transcription session) and arrived before the store was open.
    @ObservationIgnored private var waiting: [(ModelContainer) -> Void] = []

    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// Opens the store once; later calls do nothing.
    func load(_ open: @MainActor () throws -> ModelContainer) {
        guard case .loading = state else { return }
        do {
            let container = try open()
            state = .ready(container)
            let pending = waiting
            waiting = []
            pending.forEach { $0(container) }
        } catch {
            state = .failed(error)
            // Without a database there is nowhere to save the result; the raw
            // text stays and the resume prompt offers it again next launch.
            waiting = []
        }
    }

    /// Runs `work` now if the store is open, after it opens if still loading,
    /// and never if opening failed.
    func whenReady(_ work: @escaping (ModelContainer) -> Void) {
        switch state {
        case .ready(let container): work(container)
        case .loading: waiting.append(work)
        case .failed: break
        }
    }
}
