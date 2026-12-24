import SwiftUI

/// The field for new subtasks in the task list. UIKit, because SwiftUI's
/// fields let go of the keyboard for a moment at Return, and lose what is
/// typed in it.
struct SubtaskField: UIViewRepresentable {
    @Binding var title: String
    /// Return: true when something was added and the next one can be typed.
    let add: () -> Bool
    /// Return in an empty field, or the keyboard went elsewhere.
    let close: () -> Void

    func makeUIView(context: Context) -> SubtaskFieldView {
        let view = SubtaskFieldView(text: title)
        view.onChange = { title = $0 }
        view.setContentHuggingPriority(.required, for: .vertical)
        return view
    }

    // The text is the field's while it is open: setting it here would upset
    // the keyboard.
    func updateUIView(_ view: SubtaskFieldView, context: Context) {
        view.onChange = { title = $0 }
        view.onReturn = add
        view.onClose = close
    }
}

/// Two fields in one place, taking turns: after Return the empty one gets the
/// keyboard. Emptying the same field instead leaves the keyboard with the old
/// words in mind, and it corrects the next ones wrongly.
final class SubtaskFieldView: UIView, UITextFieldDelegate {
    var onChange: (String) -> Void = { _ in }
    var onReturn: () -> Bool = { false }
    var onClose: () -> Void = {}
    private(set) var field = UITextField()
    private var spare = UITextField()
    private var isSwapping = false

    init(text: String) {
        super.init(frame: .zero)
        for field in [field, spare] {
            field.placeholder = "Add subtask"
            field.font = .preferredFont(forTextStyle: .body)
            field.adjustsFontForContentSizeCategory = true
            field.returnKeyType = .done
            field.delegate = self
            field.addAction(UIAction { [weak self, weak field] _ in
                self?.onChange(field?.text ?? "")
            }, for: .editingChanged)
            field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(field)
        }
        field.text = text
        spare.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: field.intrinsicContentSize.height)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: field.intrinsicContentSize.height)
    }

    /// Takes the keyboard as soon as it is on screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { field.becomeFirstResponder() }
    }

    func textFieldShouldReturn(_ field: UITextField) -> Bool {
        // With the correction the keyboard made at Return.
        onChange(field.text ?? "")
        if onReturn() { swapFields() } else { onClose() }
        return false
    }

    func textFieldDidEndEditing(_ field: UITextField) {
        if !isSwapping { onClose() }
    }

    private func swapFields() {
        isSwapping = true
        defer { isSwapping = false }
        spare.text = ""
        spare.isHidden = false
        spare.becomeFirstResponder()
        field.isHidden = true
        swap(&field, &spare)
    }
}
