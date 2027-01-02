import Adwaita
import Foundation

/// The "Support TaskMenu" window, from Settings and the thank-you card, with
/// the Mac's words.
@MainActor
final class SupportWindow {
    let window: ApplicationWindow

    /// `onTip` runs once the page for it is asked for.
    init(application: Application, onTip: @escaping @MainActor () -> Void) {
        window = ApplicationWindow(application: application, title: "Support TaskMenu", width: 380, height: -1)
        window.resizable = false
        let icon = Image(icon: .custom(TaskMenuApp.id))
        icon.pixelSize = 72
        let coffee = Button(label: "Buy Me a Coffee").cssClass(.suggestedAction).cssClass(.pill).halign(.center)
        coffee.marginTop = 12
        coffee.onClicked { [weak window] in
            UriLauncher(uri: Constants.coffeeURL.absoluteString).launch()
            onTip()
            window?.close()
        }
        let content = Box(orientation: .vertical, spacing: 8)
        content.setMargins(24)
        content.marginTop = 6
        content.appendAll([
            icon, Label("TaskMenu is free and open source").cssClass(.title4),
            Self.text("If it helps you, you can leave a tip. Tips help keep it going and don't unlock anything."),
            coffee, Self.text("Opens buymeacoffee.com in your browser.").cssClass(.caption),
        ])
        window.setContent(ToolbarView(content: content, topBar: HeaderBar()))
        for keys in ["Escape", "<Control>w"] {
            window.addKeyboardShortcut(keys) { [weak window] in
                window?.close()
                return true
            }
        }
        _ = coffee.grabFocus()
    }

    private static func text(_ text: String) -> Label {
        let label = Label(text).cssClass(.dimLabel)
        label.wrap = true
        label.maxWidthChars = 40
        label.justify = .center
        return label
    }
}
