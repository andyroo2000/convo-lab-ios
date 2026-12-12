import SwiftUI

struct PracticeReplyMotion: ViewModifier {
    let model: PracticeModel
    let reader: ScrollViewProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scene
    @State private var manualScrollID: String?
    @State private var userScrolling = false

    private var enabled: Bool {
        PracticeArrival.enabled(active: scene == .active, reduceMotion: reduceMotion, voiceOver: voiceOver)
    }

    func body(content: Content) -> some View {
        content
            .onAppear { model.animatesReplies = enabled }
            .onChange(of: enabled) { _, enabled in
                model.animatesReplies = enabled
                if !enabled { endMotion() }
            }
            .onDisappear { model.animatesReplies = false; endMotion() }
            .task(id: model.introduction) { await model.advanceIntroduction() }
            .onChange(of: model.preparation) { _, stage in
                if stage != nil || model.session?.state.turns.isEmpty == true {
                    reader.scrollTo("practice-start", anchor: .top)
                }
            }
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .interacting || phase == .decelerating
                if phase == .interacting { manualScrollID = model.arrival?.request.requestId }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                followKeyboard()
            }
            .onChange(of: model.arrival?.phase) { followReply() }
            .onChange(of: model.arrival?.lateQuestionID) {
                if model.arrival?.lateQuestionID != nil { followReply() }
            }
            .onChange(of: model.session?.state.turns.last?.id, initial: true) { restoreScroll() }
    }

    private func endMotion() {
        model.arrival = nil
        model.introduction = .settled
    }

    private func followKeyboard() {
        guard !userScrolling, model.interactive, model.showsComposer else { return }
        reader.scrollTo("practice-tail", anchor: .bottom)
    }

    private func restoreScroll() {
        guard model.arrival == nil, let turns = model.session?.state.turns else { return }
        if let target = PracticeTranscriptRow.scrollTarget(for: turns) {
            reader.scrollTo(target, anchor: .top)
        } else if !turns.isEmpty {
            reader.scrollTo("practice-tail", anchor: .bottom)
        }
    }

    private func followReply() {
        guard let arrival = model.arrival, arrival.request.requestId != manualScrollID else { return }
        withAnimation(.easeInOut(duration: arrival.phase.duration)) { reader.scrollTo("practice-tail", anchor: .bottom) }
    }
}

struct PracticeBadgePop: ViewModifier {
    let animate: Bool
    @State private var appeared = false

    func body(content: Content) -> some View {
        if animate {
            content.keyframeAnimator(initialValue: 0.68, trigger: appeared) { badge, scale in
                badge.scaleEffect(scale).opacity(min(1, (scale - 0.68) * 4))
            } keyframes: { _ in
                CubicKeyframe(1.08, duration: 0.234)
                CubicKeyframe(1.0, duration: 0.126)
            }.onAppear { appeared = true }
        } else { content }
    }
}

struct PracticeTypingDots: View {
    @State private var started = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
            HStack(spacing: 6) {
                ForEach(0..<3) { index in
                    let elapsed = max(0, clock.date.timeIntervalSince(started) - Double(index) * 0.13)
                    let lift = max(0, sin(elapsed * 2 * .pi / 1.05))
                    Circle().fill(Color(red: 0.35, green: 0.46, blue: 0.57))
                        .frame(width: 7, height: 7).offset(y: -5 * lift).opacity(0.65 + 0.35 * lift)
                }
            }.frame(width: 50, height: 28)
        }.accessibilityHidden(true)
    }
}
