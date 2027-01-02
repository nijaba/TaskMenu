import AuthenticationServices
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TaskMenu

final class LoopbackSignInTests: XCTestCase {
    private func answer(_ line: String) -> URL? {
        LoopbackListener.answer(in: line + "\r\nHost: 127.0.0.1\r\n\r\n", port: 4000, path: "/oauth2redirect", state: "s1")
    }

    func testOnlyTheAnswerToThisSignInCounts() {
        XCTAssertEqual(
            answer("GET /oauth2redirect?state=s1&code=4/0Ab HTTP/1.1")?.absoluteString,
            "http://127.0.0.1:4000/oauth2redirect?state=s1&code=4/0Ab"
        )
        XCTAssertNotNil(answer("GET /oauth2redirect?error=access_denied&state=s1 HTTP/1.1"))
        XCTAssertNil(answer("GET /oauth2redirect?state=other&code=1 HTTP/1.1"))
        XCTAssertNil(answer("GET /oauth2redirect?code=1 HTTP/1.1"))
        XCTAssertNil(answer("GET /favicon.ico?state=s1 HTTP/1.1"))
        XCTAssertNil(answer("POST /oauth2redirect?state=s1&code=1 HTTP/1.1"))
        XCTAssertNil(answer(""))
    }

    /// The whole way: Google's page opens, the browser comes back to this computer.
    func testTheBrowserBringsTheAnswer() async throws {
        let (pages, opened) = AsyncStream<String>.makeStream()
        let signIn = Task { @MainActor in
            ASWebAuthenticationSession.openPage = { page in
                opened.yield(page.absoluteString)
                return true
            }
            let authenticator = LoopbackWebAuthenticator()
            let redirect = try XCTUnwrap(try authenticator.redirectURI())
            let page = try XCTUnwrap(URL(string: "https://example.com/?state=s1&back=\(redirect)"))
            return try await authenticator.authenticate(url: page, callbackScheme: "http", presentationContextProvider: Anchor())
        }
        var iterator = pages.makeAsyncIterator()
        let next = await iterator.next()
        let page = try XCTUnwrap(next)
        let redirect = try XCTUnwrap(page.components(separatedBy: "back=").last)
        XCTAssertTrue(redirect.hasPrefix("http://127.0.0.1:"))

        let stranger = try await status(redirect + "?state=wrong&code=1")
        XCTAssertEqual(stranger, 404)
        let google = try await status(redirect + "?state=s1&code=abc")
        XCTAssertEqual(google, 200)
        let answer = try await signIn.value
        let code = try await MainActor.run {
            try OAuthCallbackParser.authorizationCode(from: answer, expectedState: "s1", expectedScheme: "http")
        }
        XCTAssertEqual(code, "abc")
    }

    func testCancelClosesThePort() async throws {
        let listener = try LoopbackListener()
        listener.start(path: "/p", state: "s") { _ in XCTFail("No answer was sent") }
        listener.stop()
        try await Task.sleep(for: .milliseconds(600))
        do {
            _ = try await status("http://127.0.0.1:\(listener.port)/p?state=s")
            XCTFail("Still open")
        } catch {}
    }

    /// Google wants the same address again with the code, and a desktop
    /// client's secret, also to renew the sign-in.
    func testGoogleGetsTheAddressAndTheSecret() async throws {
        MockURLProtocol.reset()
        defer { MockURLProtocol.reset() }
        MockURLProtocol.requestHandler = { request in
            let json = request.url?.absoluteString == SharedConstants.googleTokenURL
                ? #"{"access_token":"a","refresh_token":"r","expires_in":3600,"token_type":"Bearer"}"#
                : #"{"email":"a@example.com","sub":"1"}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }
        let page = try await MainActor.run { LoopbackAnswer() }
        let auth = await GoogleAuthService(
            keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService(),
            session: MockURLProtocol.mockSession(), webAuthenticator: page
        )
        try await auth.signIn()
        let sent = await page.sent
        XCTAssertEqual(sent, LoopbackAnswer.address)
        _ = try await GoogleTokenRefresher(session: MockURLProtocol.mockSession()).refresh(refreshToken: "r")

        let bodies = MockURLProtocol.requestLog.filter { $0.url?.absoluteString == SharedConstants.googleTokenURL }
            .map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding ?? "" }
        XCTAssertEqual(bodies.count, 2)
        XCTAssertTrue(bodies.allSatisfy { $0.contains("client_secret=test-secret") }, "\(bodies)")
        XCTAssertTrue(bodies.first?.contains("redirect_uri=\(LoopbackAnswer.address)") == true, "\(bodies)")
    }

    private func status(_ address: String) async throws -> Int? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        let (_, response) = try await URLSession(configuration: configuration).data(from: XCTUnwrap(URL(string: address)))
        return (response as? HTTPURLResponse)?.statusCode
    }
}

/// Answers at once, as the browser would at the loopback address.
@MainActor
private final class LoopbackAnswer: WebAuthenticating {
    nonisolated static let address = "http://127.0.0.1:4000/oauth2redirect"
    private(set) var sent: String?

    func redirectURI() throws -> String? { Self.address }

    func authenticate(
        url: URL, callbackScheme: String,
        presentationContextProvider: any ASWebAuthenticationPresentationContextProviding
    ) async throws -> URL {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        sent = items.first { $0.name == "redirect_uri" }?.value
        let state = items.first { $0.name == "state" }?.value ?? ""
        guard let answer = URL(string: "\(Self.address)?code=c&state=\(state)") else { throw GoogleAuthError.invalidCallback }
        return answer
    }
}

@MainActor
private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { ASPresentationAnchor() }
}
