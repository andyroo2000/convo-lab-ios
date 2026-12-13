import SwiftUI

nonisolated enum PracticeBubbleMotion {
    case still, pop, typing, paused, retyping

    var typingDots: Bool { self == .typing || self == .paused || self == .retyping }

    // Pause in place. A restart gets fresh dots, while the reply gets an
    // independent full-size bubble inside the same transcript row.
    var surface: Self { self == .paused ? .typing : self }
}

struct PracticeTailPop: ViewModifier {
    let motion: PracticeBubbleMotion
    let learner: Bool
    @State private var appeared = false

    private struct Frame {
        var scale = 0.79
        var opacity = 0.0
    }

    private let curve = UnitCurve.bezier(startControlPoint: .init(x: 0.24, y: 0.65),
                                         endControlPoint: .init(x: 0.36, y: 1))

    func body(content: Content) -> some View {
        if motion == .still {
            content
        } else {
            content.keyframeAnimator(initialValue: Frame(), trigger: appeared) { bubble, frame in
                // Scale around the notch 34 points below the top edge.
                bubble.scaleEffect(frame.scale, anchor: learner ? .topTrailing : .topLeading)
                    .offset(y: 34 * (1 - frame.scale))
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.024, duration: 0.22, timingCurve: curve)
                    LinearKeyframe(1, duration: 0.18, timingCurve: curve)
                }
                KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.22, timingCurve: curve) }
            }
            .onAppear { appeared = true }
            .opacity(motion == .paused ? 0 : 1)
            .animation(.easeIn(duration: 0.18), value: motion == .paused)
        }
    }
}
