import SwiftUI
import UIKit

struct PracticeText: UIViewRepresentable {
    let text: String
    let knownKanji: Set<Character>
    var learner = false
    var segments: [JournalSegment] = []
    var heading = false
    @Environment(\.journalTypography) private var typography

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false; view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 2, right: 0)
        view.textContainer.lineFragmentPadding = 0
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let content = attributedText(using: typography)
        view.attributedText = content
        view.accessibilityLabel = content.string
    }

    func attributedText(using style: JournalTypography) -> NSAttributedString {
        let size = heading ? style.size + 4 : style.size
        let font = learner ? style.unscaledFont : tutorFont(size: size)
        let japanese = style.unscaledFont.withSize(size)
        let pieces = segments.isEmpty ? [JournalSegment(text: text, reading: text, kind: .plain, suggestion: nil, suggestionReading: nil, explanation: nil, explanationReading: nil)] : segments
        let content = NSMutableAttributedString()
        for piece in pieces {
            let document = StudyRubyDocument.parse(piece.reading, knownKanji: knownKanji)
            let value = NSMutableAttributedString(attributedString: document.attributedString(pointSize: size, weight: .regular,
                color: learner ? UIColor(red: 0.22, green: 0.35, blue: 0.18, alpha: 1) : JournalPopoverStyle.ink,
                alignment: .left, extraLineSpacing: 6, font: font))
            if !learner { JournalCorrectionFonts.applyJapanese(to: value, font: japanese) }
            if piece.kind.isHighlighted { highlight(value, optional: piece.kind == .optional) }
            JournalRubyTypography.compact(value)
            content.append(value)
        }
        return content
    }

    private func tutorFont(size: CGFloat) -> UIFont {
        let body = UIFont(name: "CrimsonPro-Regular", size: size) ?? .systemFont(ofSize: size)
        guard heading, let title = body.fontDescriptor.withSymbolicTraits(.traitBold) else { return body }
        return UIFont(descriptor: title, size: size)
    }

    private func highlight(_ value: NSMutableAttributedString, optional: Bool) {
        let range = NSRange(location: 0, length: value.length)
        value.addAttributes([.backgroundColor: optional ? UIColor(red: 0.97, green: 0.94, blue: 0.82, alpha: 1) : UIColor(red: 0.98, green: 0.90, blue: 0.91, alpha: 1),
            .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: optional ? UIColor.systemBrown : UIColor.systemPink], range: range)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let available = proposal.width, available.isFinite else { return nil }
        guard context.environment.isPracticeBubble, let content = uiView.attributedText else {
            return uiView.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude))
        }
        // UITextView takes all proposed space. Fit short messages first, then let
        // TextKit wrap and measure the ruby and its insets at the final width.
        let width = min(available, ceil(content.size().width) + 1)
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: size.height)
    }
}
