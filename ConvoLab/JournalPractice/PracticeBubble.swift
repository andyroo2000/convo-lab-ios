import SwiftUI

struct PracticeBubble<Content: View>: View {
    var learner = false
    let avatar: String?
    var isCorrect = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if !learner { portrait }
            VStack(alignment: .trailing, spacing: -10) {
                content().frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    .background(learner ? PracticeStyle.green : PracticeStyle.blue, in: PracticeBubbleShape(right: learner))
                    .overlay { PracticeBubbleShape(right: learner).stroke(learner ? PracticeStyle.greenBorder : PracticeStyle.blueBorder) }
                if isCorrect { reaction.padding(.trailing, 12) }
            }
            if learner { portrait }
        }
    }

    private var reaction: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.thumbsup").accessibilityHidden(true)
            Text("いいですね！").font(.custom("HiraginoMinchoProN-W6", size: 16))
                .accessibilityLabel("Correct. いいですね！")
        }
        .foregroundStyle(PracticeStyle.feedback)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(PracticeStyle.paper, in: Capsule())
        .overlay(Capsule().stroke(PracticeStyle.greenBorder))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
    }

    private var portrait: some View {
        VStack(spacing: 2) {
            JournalAvatar(url: avatar).frame(width: 80, height: 80).background(.white, in: Circle()).clipShape(Circle())
                .overlay(Circle().stroke(learner ? PracticeStyle.greenBorder : PracticeStyle.blueBorder))
                .accessibilityLabel(learner ? "Your selected narrator" : "Your tutor")
            if !learner { Text("先生").font(.custom("HiraginoMinchoProN-W3", size: 17)).foregroundStyle(.secondary) }
        }.frame(width: 80)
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
    static let blue = Color(red: 0.90, green: 0.94, blue: 0.99)
    static let blueBorder = Color(red: 0.83, green: 0.89, blue: 0.97)
    static let green = Color(red: 0.93, green: 0.95, blue: 0.89)
    static let greenBorder = Color(red: 0.80, green: 0.86, blue: 0.74)
    static let feedback = Color(red: 0.20, green: 0.39, blue: 0.24)
    static let accent = Color(red: 0.28, green: 0.50, blue: 0.21)
    static let paper = Color(red: 0.985, green: 0.977, blue: 0.954)
}

struct PracticeButtonStyle: ButtonStyle {
    var secondary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 17, weight: .medium)).padding(.horizontal, 20).padding(.vertical, 13)
            .foregroundStyle(secondary ? PracticeStyle.accent : .white)
            .background(secondary ? Color.white : PracticeStyle.accent, in: Capsule())
            .overlay(Capsule().stroke(PracticeStyle.accent))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
