import UIKit

class JournalPopoverBackground: UIPopoverBackgroundView {
    class var headerColor: UIColor { .white }
    static let cornerRadius: CGFloat = 24
    static let pointerHeight: CGFloat = 8
    private var offset: CGFloat = 0
    private var direction: UIPopoverArrowDirection = .up
    private let bubble = CAShapeLayer()
    private let headerCap = CAShapeLayer()
    private let outline = CAShapeLayer()

    override var arrowOffset: CGFloat {
        get { offset }
        set { offset = newValue; setNeedsLayout() }
    }
    override var arrowDirection: UIPopoverArrowDirection {
        get { direction }
        set { direction = newValue; setNeedsLayout() }
    }
    override class func arrowBase() -> CGFloat { 24 }
    override class func arrowHeight() -> CGFloat { pointerHeight }
    override class func contentViewInsets() -> UIEdgeInsets { UIEdgeInsets(top: 1, left: 1, bottom: 1, right: 1) }
    override class var wantsDefaultContentAppearance: Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(bubble)
        layer.addSublayer(headerCap)
        layer.addSublayer(outline)
        outline.fillColor = nil
        outline.lineJoin = .round
        bubble.fillColor = UIColor.white.cgColor
        bubble.strokeColor = nil
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let top = direction == .up
        headerCap.fillColor = Self.headerColor.cgColor
        let body = bounds.insetBy(dx: 0.5, dy: 0.5)
            .inset(by: UIEdgeInsets(top: top ? Self.pointerHeight : 0, left: 0, bottom: top ? 0 : Self.pointerHeight, right: 0))
        let path = UIBezierPath(roundedRect: body, cornerRadius: Self.cornerRadius)
        // Place the arrow on the shared silhouette without an interior border.
        let x = min(body.maxX - 36, max(body.minX + 36, bounds.midX + offset))
        let y = top ? body.minY : body.maxY
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: x - 12, y: y))
        arrow.addLine(to: CGPoint(x: x, y: y + (top ? -Self.pointerHeight : Self.pointerHeight)))
        arrow.addLine(to: CGPoint(x: x + 12, y: y))
        arrow.close()
        let silhouette = path.cgPath.union(arrow.cgPath)
        bubble.path = silhouette
        outline.path = silhouette
        outline.strokeColor = JournalPopoverStyle.tutorOutline.resolvedColor(with: traitCollection).cgColor
        // Match the header at both top corners even when UIKit puts the pointer below.
        let cap = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
                         height: body.minY + 2 * Self.cornerRadius)
        headerCap.path = silhouette.intersection(CGPath(rect: cap, transform: nil))
        layer.shadowPath = silhouette
        // Apply after UIKit's layout so its default popover shadow cannot replace the softer style.
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 7
        layer.shadowOffset = CGSize(width: 0, height: 2)
    }
}

final class JournalEditPopoverBackground: JournalPopoverBackground {
    override class var headerColor: UIColor { JournalPopoverStyle.editHeader }
}
