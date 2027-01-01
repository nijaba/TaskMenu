import Adwaita
import Foundation

/// The open task's title. It wraps, up to three lines, but stays one
/// paragraph as in Google Tasks: Return is `onReturn`, and a pasted line
/// break becomes a space.
@MainActor
final class TaskTitleField {
    private let box = TextBox(name: "Title", lines: 1...3, keepsHeight: true)
    /// GTK's text field takes no line from CSS.
    private lazy var line = box.typed.buffer.createTag(name: nil)
    var onReturn: @MainActor () -> Void = {}

    init() {
        box.typed.addCSSClass("task-title")
        line.strikethrough = true
        box.typed.buffer.onChanged { [weak self] in
            self?.crossOut()
            self?.removeLineBreaks()
        }
        let keys = EventControllerKey()
        // Before the text field takes Return.
        keys.propagationPhase = .capture
        keys.onKeyPressed { [weak self] (event: KeyEvent) in
            guard let self, event.isReturn else { return false }
            onReturn()
            return true
        }
        box.typed.addController(keys)
    }

    var widget: Widget { box.widget }

    var text: String {
        get { box.text }
        set { box.text = Self.singleParagraph(newValue) }
    }

    /// For a task that is done.
    var isCrossedOut = false {
        didSet {
            guard isCrossedOut != oldValue else { return }
            if isCrossedOut { box.typed.addCSSClass("done") } else { box.typed.removeCSSClass("done") }
            crossOut()
        }
    }

    private func crossOut() {
        let buffer = box.typed.buffer
        let all = 0..<buffer.charCount
        if isCrossedOut { buffer.applyTag(line, in: all) } else { buffer.removeTag(line, in: all) }
    }

    func focus() { box.focus() }

    func fitLines() { box.fitLines() }

    /// Line breaks become spaces, one for one, so the cursor keeps its place.
    nonisolated static func singleParagraph(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            scalars.append(CharacterSet.newlines.contains(scalar) ? " " : scalar)
        }
        return String(scalars)
    }

    private func removeLineBreaks() {
        let typed = box.text
        let flat = Self.singleParagraph(typed)
        guard flat != typed else { return }
        // Not inside the change: a paste still has its own place in the text.
        Task { @MainActor [box] in
            let flat = Self.singleParagraph(box.text)
            guard flat != box.text else { return }
            let selection = box.typed.buffer.selectedRange
            box.typed.text = flat
            box.typed.buffer.select(range: selection)
        }
    }
}

extension KeyEvent {
    var isReturn: Bool { isKey(.return) || keyval == 0xFF8D }
}
