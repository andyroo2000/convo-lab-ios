import SwiftUI
import UIKit

struct JournalDeviceWritingField: UIViewRepresentable {
    @Environment(\.journalWritingFocus) private var focusChanged
    @Binding var text: String
    var label: String
    let placeholder: String
    var minimumLines = 4
    var autofocus = false
    var showsDoneButton = false
    var chatSend: (() -> Void)?
    @Environment(\.journalTypography) private var typography
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> JournalWritingTextView {
        let view = JournalWritingTextView()
        if showsDoneButton {
            let toolbar = UIToolbar()
            toolbar.items = [
                .flexibleSpace(),
                UIBarButtonItem(barButtonSystemItem: .done, target: view, action: #selector(UIResponder.resignFirstResponder))
            ]
            toolbar.sizeToFit()
            view.inputAccessoryView = toolbar
        }
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: JournalWritingTextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.focusChanged = focusChanged
        view.focusOnAppearance = autofocus
        view.chatSend = chatSend
        view.accessibilityLabel = label
        view.setEditingEnabled(enabled)
        view.placeholderText = placeholder
        view.configure(text: text, font: typography.unscaledFont.withSize(typography.size * scale))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: JournalWritingTextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.fittingSize(width: width, minimumLines: minimumLines)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var focusChanged: (CGRect?) -> Void = { _ in }
        init(text: Binding<String>) { self.text = text }

        func textViewDidBeginEditing(_ textView: UITextView) {
            focusChanged(textView.window.map { $0.convert($0.bounds, to: nil) })
        }
        func textViewDidEndEditing(_ textView: UITextView) { focusChanged(nil) }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            (textView as? JournalWritingTextView)?.consumeChatReturn(text) != true
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? JournalWritingTextView)?.requestCaretReveal()
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? JournalWritingTextView)?.requestCaretReveal()
            text.wrappedValue = textView.text
            textView.invalidateIntrinsicContentSize()
            (textView as? JournalWritingTextView)?.updatePlaceholder()
        }
    }
}

class JournalWritingTextView: UITextView {
    var chatSend: (() -> Void)? {
        didSet {
            guard (oldValue == nil) != (chatSend == nil) else { return }
            returnKeyType = chatSend == nil ? .default : .send
            isScrollEnabled = chatSend != nil
        }
    }
    private var insertingBreak = false

    func consumeChatReturn(_ replacement: String) -> Bool {
        guard replacement == "\n", !insertingBreak, markedTextRange == nil, let chatSend else { return false }
        chatSend()
        return true
    }

    override var keyCommands: [UIKeyCommand]? {
        guard chatSend != nil, markedTextRange == nil else { return super.keyCommands }
        let command = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(insertChatBreak))
        command.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [command]
    }

    override func paste(_ sender: Any?) {
        // UIKit also delivers a pasted newline to shouldChangeTextIn as "\n".
        if chatSend != nil && UIPasteboard.general.string == "\n" { insertChatBreak() }
        else { super.paste(sender) }
    }

    @objc private func insertChatBreak() {
        insertingBreak = true
        defer { insertingBreak = false }
        insertText("\n")
    }

    var placeholderText = "今日は…"
    var focusOnAppearance = false
    private var didAutofocus = false
    private var requestedEditingEnabled = true
    private var needsCaretReveal = false
    private let placeholder: UITextView
    private let placeholderStorage: NSTextStorage
    private let notebookStorage: NSTextStorage
    private var writingFont = UIFont.systemFont(ofSize: 20)

    init() {
        let storage = NSTextStorage()
        notebookStorage = storage
        let previewStorage = NSTextStorage()
        placeholderStorage = previewStorage
        placeholder = UITextView(frame: .zero, textContainer: Self.notebookContainer(storage: previewStorage))
        super.init(frame: .zero, textContainer: Self.notebookContainer(storage: storage))
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Use the editor's TextKit metrics, including fixed paragraph height and Japanese font fallback.
        placeholder.backgroundColor = .clear
        placeholder.textContainerInset = .zero
        placeholder.textContainer.lineFragmentPadding = 0
        placeholder.isScrollEnabled = false
        placeholder.isEditable = false
        placeholder.isSelectable = false
        placeholder.isAccessibilityElement = false
        placeholder.accessibilityElementsHidden = true
        placeholder.isUserInteractionEnabled = false
        addSubview(placeholder)
    }

    private static func notebookContainer(storage: NSTextStorage) -> NSTextContainer {
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        let layout = NSLayoutManager()
        // Hiragino fonts include leading beyond the paragraph height; the paper already supplies it.
        layout.usesFontLeading = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return container
    }

    required init?(coder: NSCoder) { nil }

    func setEditingEnabled(_ enabled: Bool) {
        requestedEditingEnabled = enabled
        guard isEditable != enabled else { return }
        // Resigning first responder inside updateUIView reenters SwiftUI's responder graph.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isEditable = self.requestedEditingEnabled
        }
    }

    func configure(text: String, font: UIFont) {
        // Never replace marked text or reset the selection during Japanese composition.
        guard markedTextRange == nil else { return }
        let needsStyle = writingFont != font || attributedText.length == 0
        writingFont = font
        let style = NSMutableAttributedString(string: " ", attributes: [.font: font, .foregroundColor: writingColor])
        if chatSend == nil { JournalPaperText.align(style, font: font) }
        let attributes = style.attributes(at: 0, effectiveRange: nil)
        if !(self.text as NSString).isEqual(to: text) || needsStyle {
            let selection = selectedRange
            attributedText = NSAttributedString(string: text, attributes: attributes)
            let start = min(selection.location, (text as NSString).length)
            selectedRange = NSRange(location: start, length: min(selection.length, (text as NSString).length - start))
            invalidateIntrinsicContentSize()
        }
        typingAttributes = attributes
        var placeholderAttributes = attributes
        placeholderAttributes[.foregroundColor] = UIColor.placeholderText
        placeholder.attributedText = NSAttributedString(string: placeholderText, attributes: placeholderAttributes)
        updatePlaceholder()
    }

    func fittingSize(width: CGFloat, minimumLines: Int) -> CGSize {
        let measured = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        if chatSend != nil {
            let line = ceil(writingFont.lineHeight)
            return CGSize(width: width, height: min(max(line, ceil(measured.height)), min(136, 4 * line)))
        }
        let minimumHeight = writingFont.pointSize * JournalPaperText.linePitch * CGFloat(minimumLines)
        return CGSize(width: width, height: max(minimumHeight, ceil(measured.height)))
    }
    private var writingColor: UIColor {
        chatSend == nil ? JournalPopoverStyle.ink : UIColor(red: 0.22, green: 0.35, blue: 0.18, alpha: 1)
    }

    func updatePlaceholder() {
        placeholder.isHidden = !text.isEmpty
        setNeedsLayout()
    }

    func requestCaretReveal() {
        needsCaretReveal = true
        setNeedsLayout()
    }

    private func revealCaret() {
        guard needsCaretReveal else { return }
        needsCaretReveal = false
        guard isFirstResponder, let selection = selectedTextRange else { return }
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled {
                let caret = caretRect(for: selection.end).insetBy(dx: 0, dy: -12)
                scroll.scrollRectToVisible(convert(caret, to: scroll), animated: false)
                return
            }
            ancestor = view.superview
        }
    }

    private func focusIfRequested() {
        guard focusOnAppearance, !didAutofocus, window != nil, isEditable else { return }
        didAutofocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, self.isEditable else { return }
            self.becomeFirstResponder()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        focusIfRequested()
        revealCaret()
        placeholder.frame = CGRect(origin: .zero, size: bounds.size)
    }
}
