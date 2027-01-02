import Foundation

public final class ASPresentationAnchor {
    public init() {}
}

@MainActor
public protocol ASWebAuthenticationPresentationContextProviding: AnyObject {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor
}

public struct ASWebAuthenticationSessionError {
    public static let errorDomain = "ASWebAuthenticationSession"
    public enum Code: Int { case canceledLogin = 1 }
}

/// Signs in through the default browser. Google sends the answer to the
/// app's own link scheme, which the installed .desktop file opens with
/// TaskMenu; the app hands it to `handleCallback`.
@MainActor
public final class ASWebAuthenticationSession {
    public enum Callback: Sendable { case customScheme(String) }

    /// Opens a page in the browser. Set by the app at launch.
    public static var openPage: (URL) -> Bool = { _ in false }
    private static var current: ASWebAuthenticationSession?

    private let url: URL
    private let scheme: String
    private var completionHandler: (@Sendable (URL?, (any Error)?) -> Void)?
    public weak var presentationContextProvider: (any ASWebAuthenticationPresentationContextProviding)?
    public var prefersEphemeralWebBrowserSession = false

    public nonisolated init(
        url: URL,
        callback: Callback,
        completionHandler: @escaping @Sendable (URL?, (any Error)?) -> Void
    ) {
        self.url = url
        switch callback {
        case .customScheme(let scheme): self.scheme = scheme
        }
        self.completionHandler = completionHandler
    }

    public func start() -> Bool {
        Self.current?.cancel()
        guard Self.openPage(url) else { return false }
        Self.current = self
        return true
    }

    public func cancel() {
        finish(nil, NSError(
            domain: ASWebAuthenticationSessionError.errorDomain,
            code: ASWebAuthenticationSessionError.Code.canceledLogin.rawValue
        ))
    }

    /// The browser does not tell when its page is closed, so the app offers
    /// Cancel itself.
    public static func cancelCurrent() { current?.cancel() }

    /// Whether the link was the answer to a sign-in that is waiting for it.
    @discardableResult
    public static func handleCallback(_ url: URL) -> Bool {
        guard let session = current, url.scheme?.lowercased() == session.scheme.lowercased() else { return false }
        session.finish(url, nil)
        return true
    }

    private func finish(_ url: URL?, _ error: (any Error)?) {
        if Self.current === self { Self.current = nil }
        let handler = completionHandler
        completionHandler = nil
        handler?(url, error)
    }
}
