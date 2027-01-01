import Adwaita
import Foundation

/// The app's questions, as the desktop's own dialogs.
@MainActor
enum Questions {
    struct Choice {
        let id: String
        let title: String
        var appearance: AdwResponseAppearance = .default
    }

    static let cancel = "cancel"

    /// The answer's ID; `cancel` when it was closed.
    static func ask(_ title: String, detail: String, choices: [Choice], cancelTitle: String = "Cancel", over parent: Widget) async -> String {
        let dialog = AlertDialog(heading: title, body: detail)
        dialog.addResponse(cancel, label: cancelTitle)
        for choice in choices {
            dialog.addResponse(choice.id, label: choice.title, appearance: choice.appearance)
        }
        dialog.closeResponse = cancel
        return await dialog.choose(parent: parent)
    }

    /// One of the Mac's questions, with its own buttons; nil when it was closed.
    static func ask(_ alert: InAppAlert, over parent: Widget) async -> InAppAlert.Button? {
        let cancelButton = alert.buttons.first { $0.role == .cancel }
        let others = alert.buttons.filter { $0.role != .cancel }
        let answer = await ask(
            alert.title, detail: alert.message,
            choices: others.enumerated().map { index, button in
                Choice(
                    id: String(index), title: button.title,
                    appearance: button.role == .destructive ? .destructive : .default
                )
            },
            cancelTitle: cancelButton?.title ?? "Cancel", over: parent
        )
        return Int(answer).map { others[$0] } ?? cancelButton
    }

    static func confirm(_ title: String, detail: String, button: String, over parent: Widget) async -> Bool {
        let choice = Choice(id: "yes", title: button, appearance: .destructive)
        return await ask(title, detail: detail, choices: [choice], over: parent) == choice.id
    }

    /// Asked before anything typed is lost.
    static func discard(_ title: String, detail: String, button: String = "Discard", over parent: Widget) async -> Bool {
        let choice = Choice(id: "discard", title: button, appearance: .destructive)
        return await ask(title, detail: detail, choices: [choice], cancelTitle: "Keep Editing", over: parent) == choice.id
    }

    /// The text typed; nil when canceled or blank.
    static func text(_ title: String, initial: String = "", button: String, over parent: Widget) async -> String? {
        let dialog = AlertDialog(heading: title, body: nil)
        let entry = Entry()
        entry.text = initial
        entry.activatesDefault = true
        dialog.extraChild = entry
        dialog.focusWidget = entry
        dialog.addResponse(cancel, label: "Cancel")
        dialog.addResponse("ok", label: button, appearance: .suggested)
        dialog.defaultResponse = "ok"
        dialog.closeResponse = cancel
        guard await dialog.choose(parent: parent) == "ok" else { return nil }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
