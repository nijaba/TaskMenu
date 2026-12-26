import Adwaita
import Foundation

/// The row of Settings that copies them to the clipboard and back, as text.
@MainActor
final class SettingsTransferSection {
    private static let hint = "Copy settings as text, or paste them from another device."

    private(set) lazy var widget = makeWidget()
    private let store: UbuntuSettingsStore
    private let status = SettingsWindow.text().cssClass(.dimLabel)
    private var importing: SettingsImportDialog?

    init(state: AppState, desktop: DesktopPresence) {
        store = UbuntuSettingsStore(
            state: state, iconCount: { desktop.iconCount }, setIconCount: { desktop.iconCount = $0 }
        )
    }

    private func makeWidget() -> Widget {
        let export = Button(label: "Export Settings")
        export.onClicked { [weak self] in self?.export() }
        let paste = Button(label: "Import Settings…")
        paste.onClicked { [weak self] in self?.openImport() }
        let buttons = Box(orientation: .horizontal, spacing: 8)
        buttons.appendAll([export, paste])
        status.text = Self.hint
        let row = Box(orientation: .vertical, spacing: 6).margins(12)
        row.appendAll([buttons, status])
        return row
    }

    private func export() {
        widget.clipboard.setText(store.exportText())
        status.text = "Settings copied to the clipboard"
    }

    private func openImport() {
        guard importing == nil else { return }
        let dialog = SettingsImportDialog(store: store) { [weak self] count in
            self?.status.text = "Applied \(count) \(count == 1 ? "setting" : "settings")."
        }
        importing = dialog
        dialog.present(over: widget) { [weak self] in self?.importing = nil }
    }
}

/// Settings text to change and apply, over a list of what it would do.
@MainActor
private final class SettingsImportDialog {
    private let store: UbuntuSettingsStore
    private let onApplied: @MainActor (Int) -> Void
    private let dialog = Adwaita.Dialog()
    private let text = TextView()
    private let result = SettingsWindow.text()
    private let apply = Button(label: "Apply").cssClass(.suggestedAction)

    init(store: UbuntuSettingsStore, onApplied: @escaping @MainActor (Int) -> Void) {
        self.store = store
        self.onApplied = onApplied
        let help = SettingsWindow.text().cssClass(.dimLabel)
        help.text = "Paste exported settings below. Only the settings in the text are changed."
        text.monospace = true
        text.wrapMode = .wordChar
        text.acceptsTab = false
        text.setMargins(8)
        text.setAccessibleLabel("Settings text")
        text.onChanged { [weak self] in _ = self?.showPreview() }
        let typed = ScrolledWindow(child: text).vexpand().cssClass(.card)
        typed.minContentHeight = 160
        result.selectable = true
        result.valign = .start
        let preview = ScrolledWindow(child: result)
        preview.setPolicy(horizontal: .never, vertical: .automatic)
        preview.minContentHeight = 110

        let cancel = Button(label: "Cancel")
        cancel.onClicked { [dialog] in _ = dialog.close() }
        apply.onClicked { [weak self] in self?.applySettings() }
        let buttons = Box(orientation: .horizontal, spacing: 8).halign(.end)
        buttons.appendAll([cancel, apply])
        let box = Box(orientation: .vertical, spacing: 10).margins(12)
        box.appendAll([help, typed, preview, buttons])
        dialog.title = "Import Settings"
        dialog.contentWidth = 460
        dialog.contentHeight = 480
        dialog.child = ToolbarView(content: box, topBar: HeaderBar(title: "Import Settings"))
        dialog.focusWidget = text
    }

    func present(over parent: Widget, onClosed: @escaping @MainActor () -> Void) {
        dialog.onClosed(onClosed)
        showPreview()
        dialog.present(parent)
        Task {
            guard let copied = await parent.clipboard.readText(), text.text.isEmpty else { return }
            text.text = copied
        }
    }

    @discardableResult
    private func showPreview() -> SettingsImportPreview? {
        result.removeCSSClass(.error)
        apply.sensitive = false
        // Nothing pasted yet is not a mistake.
        guard !text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            result.text = ""
            return nil
        }
        do {
            let preview = try store.preview(text.text)
            result.text = preview.text
            apply.sensitive = !preview.changes.isEmpty
            return preview
        } catch {
            result.text = (error as? SettingsTransferError ?? .invalidJSON).message
            result.addCSSClass(.error)
            return nil
        }
    }

    private func applySettings() {
        // The settings may have changed while this was open.
        guard let preview = showPreview(), !preview.changes.isEmpty else { return }
        let count = SettingsTransfer.apply(preview, to: store)
        _ = dialog.close()
        onApplied(count)
    }
}
