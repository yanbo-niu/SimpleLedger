import SwiftUI

/// One reply of 简记. A new one appears line by line from the top and grows
/// downwards; every other one is simply there. The whole reply is laid out at
/// once, so a line that is shown never wraps again or moves.
struct ChatReveal<Content: View>: View {
    private let id: String
    private let reveals: ChatReveals
    private let content: Content
    /// Decided once: an old reply never gets any of this.
    @State private var isNew: Bool
    @State private var plan = ChatRevealPlan()
    @State private var time = 0.0
    @State private var hasStarted = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks

    init(_ id: String, _ reveals: ChatReveals, @ViewBuilder content: () -> Content) {
        self.id = id
        self.reveals = reveals
        self.content = content()
        _isNew = State(initialValue: reveals.phase(id) != .done)
    }

    var body: some View {
        if isNew {
            let isDone = reveals.phase(id) == .done
            ChatRevealLayout(plan: plan, time: time, isDone: isDone) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .coordinateSpace(.named(ChatRevealSpace.reply))
            }
            .environment(\.chatReveal, ChatRevealState(plan: plan, time: time, isDone: isDone))
            .onPreferenceChange(ChatRevealUnitsKey.self) { units in
                guard !isDone else { return }
                measure(units)
            }
            // One turn after the first measuring, when every line is known.
            .task(id: isReady) { if isReady { await run() } }
        } else {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isReady: Bool { reveals.phase(id) == .running && !plan.bottoms.isEmpty }

    private func measure(_ units: [ChatRevealUnit]) {
        var new = ChatRevealPlan(longest: reveals.longest(for: id), isPlain: reducesMotion || speaks)
        for unit in units {
            new.firstLine[unit.id] = new.bottoms.count
            new.bottoms += unit.bottoms
        }
        plan = new
    }

    private func run() async {
        guard !hasStarted else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        hasStarted = true
        let plan = plan, slowdown = ChatReveals.slowdown
        withAnimation(.linear(duration: plan.duration * slowdown)) { time = plan.duration }
        try? await Task.sleep(for: .seconds((plan.duration - plan.fade + plan.gap) * slowdown))
        reveals.advance(after: id)
        try? await Task.sleep(for: .seconds(plan.fade * slowdown))
        reveals.finish(id)
    }
}

extension View {
    /// A text of a reply: every drawn line of it appears by itself.
    func chatRevealLines() -> some View { modifier(ChatRevealLines()) }
    /// A part of a reply that appears as one: a record, the choices, a button.
    func chatRevealBlock() -> some View { modifier(ChatRevealBlock()) }
    /// The user's own sentence springs up from the input once.
    func chatArrives(_ id: String, _ reveals: ChatReveals) -> some View { modifier(ChatArrival(id: id, reveals: reveals)) }
}

// MARK: State handed to the parts of a reply

private enum ChatRevealSpace { static let reply = "chatReply" }

struct ChatRevealState: Equatable {
    var plan: ChatRevealPlan
    var time: Double
    var isDone: Bool
}

extension EnvironmentValues {
    /// nil: not a new reply, everything is simply shown.
    @Entry var chatReveal: ChatRevealState?
}

/// One text or block, with the bottom of each of its lines.
struct ChatRevealUnit: Equatable {
    let id: UUID
    let bottoms: [CGFloat]
}

private struct ChatRevealUnitsKey: PreferenceKey {
    static let defaultValue: [ChatRevealUnit] = []
    static func reduce(value: inout [ChatRevealUnit], nextValue: () -> [ChatRevealUnit]) { value += nextValue() }
}

/// Lays the reply out in full and reports only the height shown so far.
private struct ChatRevealLayout: Layout {
    let plan: ChatRevealPlan
    var time: Double
    let isDone: Bool

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        guard !isDone, let height = plan.height(at: time) else { return full }
        return CGSize(width: full.width, height: min(full.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// MARK: Parts

private struct ChatRevealLines: ViewModifier {
    @Environment(\.chatReveal) private var state
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let state {
            content
                .textRenderer(ChatLineRenderer(plan: state.plan, first: state.plan.firstLine[id], time: state.time,
                                               isDone: state.isDone))
                .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                    GeometryReader { proxy in
                        let top = proxy.frame(in: .named(ChatRevealSpace.reply)).minY
                        Color.clear.preference(key: ChatRevealUnitsKey.self, value: [ChatRevealUnit(id: id, bottoms: layouts.flatMap { text in
                            text.layout.map { top + proxy[text.origin].y + $0.typographicBounds.rect.maxY }
                        })])
                    }
                }
        } else {
            content
        }
    }
}

private struct ChatLineRenderer: TextRenderer {
    let plan: ChatRevealPlan
    let first: Int?
    var time: Double
    let isDone: Bool

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for (index, line) in layout.enumerated() {
            let shown = isDone ? 1 : first.map { plan.progress(line: $0 + index, at: time) } ?? 0
            guard shown > 0 else { continue }
            var copy = context
            copy.opacity = shown
            if !plan.isPlain { copy.translateBy(x: 0, y: (1 - shown) * ChatMotion.lineRise) }
            copy.draw(line)
        }
    }
}

private struct ChatRevealBlock: ViewModifier {
    @Environment(\.chatReveal) private var state
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let state {
            content
                .modifier(ChatBlockProgress(plan: state.plan, line: state.plan.firstLine[id], time: state.time, isDone: state.isDone))
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ChatRevealUnitsKey.self, value: [ChatRevealUnit(
                            id: id, bottoms: [proxy.frame(in: .named(ChatRevealSpace.reply)).maxY])])
                    }
                }
        } else {
            content
        }
    }
}

private struct ChatBlockProgress: ViewModifier, Animatable {
    let plan: ChatRevealPlan
    let line: Int?
    var time: Double
    let isDone: Bool

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func body(content: Content) -> some View {
        let shown = isDone ? 1 : line.map { plan.progress(line: $0, at: time) } ?? 0
        content.opacity(shown).offset(y: plan.isPlain ? 0 : (1 - shown) * ChatMotion.lineRise)
    }
}

private struct ChatArrival: ViewModifier {
    let id: String
    let reveals: ChatReveals
    @State private var isAway: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(id: String, reveals: ChatReveals) {
        self.id = id
        self.reveals = reveals
        _isAway = State(initialValue: reveals.isArriving(id))
    }

    func body(content: Content) -> some View {
        content
            .opacity(isAway ? 0 : 1)
            .offset(y: isAway && !reducesMotion ? ChatMotion.sendDistance : 0)
            .onAppear {
                guard isAway else { return }
                reveals.arrived(id)
                withAnimation(reducesMotion ? .easeOut(duration: ChatMotion.plainFade) : ChatMotion.send) { isAway = false }
            }
    }
}
