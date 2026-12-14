import Foundation

/// One account the widget can be set to: its stable Google account ID and
/// the email shown in the widget's settings.
struct TaskWidgetAccountEntry: Sendable, Equatable, Identifiable {
    let id: String
    let email: String?
}

/// Which credentials a widget uses.
enum TaskWidgetAccountResolution: Sendable, Equatable {
    case account(String)
    /// The unqualified sign-in, or nothing (signed out).
    case pending
    /// The widget was set to an account TaskMenu no longer has.
    case removed
}

/// The widget's account choices, read from the shared Keychain (stub).
enum TaskWidgetAccounts {
    static func entries(keychain: any KeychainServiceProtocol) -> [TaskWidgetAccountEntry] { [] }

    static func defaultEntry(keychain: any KeychainServiceProtocol) -> TaskWidgetAccountEntry? { nil }

    static func resolve(
        configuredAccountID: String?,
        listID: String?,
        snapshot: TaskWidgetSnapshot,
        keychain: any KeychainServiceProtocol
    ) -> TaskWidgetAccountResolution {
        .pending
    }
}
