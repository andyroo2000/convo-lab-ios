import SwiftUI

extension EnvironmentValues {
    @Entry var isPracticeBubble = false
}

struct PracticeBubble<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    private var portraitWidth: CGFloat { compact ? 46 : 76 }
    var learner = false
    let avatar: String?
    var reaction: String?
    var popReaction = false
    var motion = PracticeBubbleMotion.still
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 14 : 16) {
            if !learner { portrait }
            VStack(alignment: .leading, spacing: -21) {
                VStack(alignment: .leading, spacing: 0) {
                    if motion.typingDots { PracticeTypingDots() }
                    else { content().environment(\.isPracticeBubble, true) }
                }.padding(.horizontal, compact ? 13 : 18)
                    .padding(.vertical, 18)
                    .padding(.bottom, reaction == nil ? 0 : 6)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .background(learner ? PracticeStyle.green : PracticeStyle.blue, in: PracticeBubbleShape(right: learner))
                    .overlay { PracticeBubbleShape(right: learner).stroke(learner ? PracticeStyle.greenBorder : PracticeStyle.blueBorder) }
                    .modifier(PracticeTailPop(motion: motion, learner: learner))
                    .id(motion.surface)
                    .transition(.identity)
                if let reaction { reactionBadge(reaction).modifier(PracticeBadgePop(animate: popReaction)).padding(.leading, 9) }
            }
            if learner { portrait }
        }
        .padding(learner ? .leading : .trailing, compact ? 20 : 76)
        .frame(maxWidth: .infinity, alignment: learner ? .trailing : .leading)
    }

    private func reactionBadge(_ emoji: String) -> some View {
        Text(verbatim: emoji).font(.system(size: 22))
            .frame(width: 41, height: 41)
            .background(PracticeStyle.blue, in: Circle())
            .overlay(Circle().strokeBorder(Color(uiColor: JournalPopoverStyle.reactionRing)))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
            .accessibilityLabel("Correct")
    }

    private var portrait: some View {
        VStack(spacing: 2) {
            JournalAvatar(url: avatar).frame(width: portraitWidth, height: portraitWidth).background(.white, in: Circle()).clipShape(Circle())
                .overlay(Circle().stroke(learner ? PracticeStyle.greenBorder : PracticeStyle.blueBorder))
                .accessibilityLabel(learner ? "Your selected narrator" : "Your tutor")
            if !learner { Text("先生").font(.custom("HiraginoMinchoProN-W3", size: 17)).foregroundStyle(.secondary) }
        }.frame(width: portraitWidth)
    }
}

nonisolated struct PracticeBubbleShape: Shape {
    var right = false
    func path(in rect: CGRect) -> Path {
        let width = rect.width, height = rect.height, radius: CGFloat = 18
        var path = Path()
        path.move(to: CGPoint(x: radius, y: 0))
        path.addLine(to: CGPoint(x: width - radius, y: 0))
        path.addQuadCurve(to: CGPoint(x: width, y: radius), control: CGPoint(x: width, y: 0))
        path.addLine(to: CGPoint(x: width, y: height - radius))
        path.addQuadCurve(to: CGPoint(x: width - radius, y: height), control: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: radius, y: height))
        path.addQuadCurve(to: CGPoint(x: 0, y: height - radius), control: CGPoint(x: 0, y: height))
        path.addLine(to: CGPoint(x: 0, y: 44))
        path.addLine(to: CGPoint(x: -10, y: 34))
        path.addLine(to: CGPoint(x: 0, y: 24))
        path.addLine(to: CGPoint(x: 0, y: radius))
        path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: .zero)
        path.closeSubpath()
        return right ? path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)) : path
    }
}

enum PracticeStyle {
    static let blue = Color(red: 229 / 255, green: 239 / 255, blue: 252 / 255)
    static let blueBorder = Color(uiColor: JournalPopoverStyle.tutorOutline)
    static let green = Color(red: 237 / 255, green: 243 / 255, blue: 228 / 255)
    static let greenBorder = Color(uiColor: JournalPopoverStyle.learnerOutline)
    static let accent = Color(red: 0.28, green: 0.50, blue: 0.21)
    static let paper = Color(red: 0.985, green: 0.977, blue: 0.954)
}

struct PracticeButtonStyle: ButtonStyle {
    var secondary = false
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(compact ? .system(size: 15, weight: .medium) : .system(size: 17, weight: .medium))
            .padding(.horizontal, compact ? 14 : 20).padding(.vertical, compact ? 10 : 13).frame(minHeight: 44)
            .foregroundStyle(secondary ? PracticeStyle.accent : .white)
            .background(secondary ? Color.white : PracticeStyle.accent, in: Capsule())
            .overlay(Capsule().stroke(PracticeStyle.accent))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
