import SwiftUI

nonisolated enum PracticePreparation {
    case points, lesson

    static func waiting(for session: PracticeSession) -> Self? {
        guard session.busy else { return nil }
        let state = session.state
        if state.phase == "topics" { return state.topicsReady ? .lesson : .points }
        return state.lesson == nil && state.turns.isEmpty ? .lesson : nil
    }
}

extension PracticeModel {
    var preparation: PracticePreparation? {
        guard error == nil, session?.error == nil else { return nil }
        guard let session else { return .points }
        guard sending || session.busy else { return nil }
        if draft.pending?.action == "select" { return .lesson }
        if draft.pending?.action == "next", session.state.hasNextPoint { return .lesson }
        return PracticePreparation.waiting(for: session)
    }
}

struct PracticePreparing: View {
    let stage: PracticePreparation
    let avatar: String?

    var body: some View {
        VStack(spacing: 18) {
            JournalThinkingOrnament()
            JournalAvatar(url: avatar)
                .frame(width: 80, height: 80)
                .background(.white, in: Circle()).clipShape(Circle())
                .accessibilityHidden(true).padding(.top, 8)
            Text(stage == .points ? "練習するポイントを探しています。" : "練習問題を作っています。")
                .font(.title3)
            Text(stage == .points ? "Finding points to practice…" : "Your tutor is preparing your practice…")
                .font(.custom("CrimsonPro-Regular", size: 20, relativeTo: .body))
            JournalThinkingDots().accessibilityHidden(true)
        }.multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 32).frame(maxWidth: .infinity)
            .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
            .background(Color(red: 1, green: 0.992, blue: 0.965), in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(PracticeStyle.blueBorder) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("PracticePreparing")
    }
}
