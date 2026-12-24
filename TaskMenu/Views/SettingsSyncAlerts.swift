import AppKit

/// The settings sync's questions on the Mac. Tests answer in place of these,
/// because an `NSAlert` would wait for a click.
@MainActor
enum SettingsSyncAlerts {
    static func ask(_ offer: SettingsSyncPresentation.Offer) -> Bool {
        run(offer.title, offer.message, buttons: [offer.acceptTitle, offer.declineTitle]) == 0
    }

    /// Nil for Later.
    static func ask(_ question: SettingsSyncPresentation.ClashQuestion) -> SettingsSyncViewClash.Choice? {
        let choices = SettingsSyncViewClash.Choice.allCases
        let index = run(question.title, question.message, buttons: choices.map(question.buttonTitle) + [question.laterTitle])
        return choices.indices.contains(index) ? choices[index] : nil
    }

    private static func run(_ title: String, _ message: String, buttons: [String]) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for title in buttons { alert.addButton(withTitle: title) }
        // Escape is the last one, which changes nothing.
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
