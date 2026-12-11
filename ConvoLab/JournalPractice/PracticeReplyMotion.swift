import SwiftUI

struct PracticeReplyMotion: ViewModifier {
    let model: PracticeModel
    let reader: ScrollViewProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scene
    @State private var manualScrollID: String?

    private var enabled: Bool {
        PracticeArrival.enabled(active: scene == .active, reduceMotion: reduceMotion, voiceOver: voiceOver)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: enabled, initial: true) { _, enabled in
                model.animatesReplies = enabled
                if !enabled { model.arrival = nil }
            }
            .onDisappear { model.animatesReplies = false; model.arrival = nil }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { manualScrollID = model.arrival?.request.requestId }
            }
            .onChange(of: model.arrival?.phase) { _, phase in
                if phase == .revealed { followReply() }
            }
            .onChange(of: model.session?.state.turns.last?.id) {
                guard model.arrival == nil, let turns = model.session?.state.turns else { return }
                if let target = PracticeTranscriptRow.scrollTarget(for: turns) { reader.scrollTo(target, anchor: .top) }
            }
    }

    private func followReply() {
        guard let arrival = model.arrival, arrival.request.requestId != manualScrollID,
              let state = model.session?.state, let target = arrival.scrollTarget(in: state) else { return }
        withAnimation(.easeInOut(duration: 0.30)) { reader.scrollTo(target, anchor: .top) }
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
                CubicKeyframe(1.08, duration: 0.13)
                CubicKeyframe(1.0, duration: 0.09)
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
                    let elapsed = max(0, clock.date.timeIntervalSince(started) - Double(index) * 0.1)
                    let lift = max(0, sin(elapsed * 2 * .pi / 0.7))
                    Circle().fill(Color(red: 0.35, green: 0.46, blue: 0.57))
                        .frame(width: 7, height: 7).offset(y: -4 * lift).opacity(0.65 + 0.35 * lift)
                }
            }.frame(width: 50, height: 28)
        }.accessibilityHidden(true)
    }
}
