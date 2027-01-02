import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Extension-safe (Foundation only) refresh-token request building and
/// response/error policy shared by `GoogleAuthService` (app) and
/// `WidgetGoogleAccessTokenProvider` (extension), so the "definitive
/// rejection" rule lives in exactly one place:
///
/// - `invalid_grant` on HTTP 400/401 is a **definitive rejection** — callers
///   must clear stored credentials.
/// - `invalid_client` / `unauthorized_client` say that the app was built with
///   a wrong client ID, not that the sign-in is bad. Callers must preserve
///   stored credentials (`APIError.appNotRecognized`): a properly built copy
///   can use them again.
/// - Anything else (429, 5xx, undecodable body, network failure) is
///   **transient** — callers must preserve stored credentials and may retry
///   later.
enum GoogleTokenRefresherError: Error, Sendable {
    /// Google definitively rejected the refresh token. Callers must clear
    /// stored credentials.
    case definitiveRejection
    /// Transient failure. Callers must preserve stored credentials.
    case transient(APIError)
}

/// The result of a successful refresh.
struct GoogleTokenRefresherResult: Sendable, Equatable {
    let accessToken: String
    /// `nil` when Google's response omitted a replacement refresh token;
    /// callers must retain their existing refresh token in that case.
    let refreshToken: String?
    let expiration: Date
}

struct GoogleTokenRefresher: Sendable {
    private let session: URLSession
    private let tokenURL: String
    private let clientId: String
    private let clientSecret: String?

    init(
        session: URLSession = .googleAPI,
        tokenURL: String = SharedConstants.googleTokenURL,
        clientId: String = SharedConstants.googleClientId,
        clientSecret: String? = SharedConstants.googleClientSecret
    ) {
        self.session = session
        self.tokenURL = tokenURL
        self.clientId = clientId
        self.clientSecret = clientSecret
    }

    /// Exchanges `refreshToken` for a fresh access token.
    ///
    /// - Throws: `GoogleTokenRefresherError.definitiveRejection` when Google
    ///   rejects the refresh token outright, or
    ///   `GoogleTokenRefresherError.transient` for everything else
    ///   (network/decoding/server failures) that must not destroy stored
    ///   credentials.
    func refresh(refreshToken: String) async throws -> GoogleTokenRefresherResult {
        guard let url = URL(string: tokenURL) else {
            throw GoogleTokenRefresherError.transient(.networkError(URLError(.badURL)))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var params = [
            "refresh_token": refreshToken,
            "client_id": clientId,
            "grant_type": "refresh_token",
        ]
        params["client_secret"] = clientSecret
        request.httpBody = params.formURLEncoded().data(using: .utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw GoogleTokenRefresherError.transient(.networkError(error))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleTokenRefresherError.transient(.networkError(URLError(.badServerResponse)))
        }

        if httpResponse.statusCode != 200 {
            switch Self.rejection(statusCode: httpResponse.statusCode, data: data) {
            case "invalid_grant":
                throw GoogleTokenRefresherError.definitiveRejection
            case "invalid_client", "unauthorized_client":
                throw GoogleTokenRefresherError.transient(.appNotRecognized)
            default:
                break
            }
            throw GoogleTokenRefresherError.transient(
                .serverError(httpResponse.statusCode, String(data: data, encoding: .utf8))
            )
        }

        let decoded: RefreshTokenResponse
        do {
            decoded = try JSONDecoder().decode(RefreshTokenResponse.self, from: data)
        } catch {
            throw GoogleTokenRefresherError.transient(.decodingError(error))
        }

        return GoogleTokenRefresherResult(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            expiration: Date().addingTimeInterval(TimeInterval(decoded.expiresIn))
        )
    }

    /// Google's OAuth error code in a 400/401 answer. Nil for everything else
    /// (including an undecodable 400/401 body), which is transient, so a
    /// flaky proxy or gateway cannot destroy a valid refresh token.
    private static func rejection(statusCode: Int, data: Data) -> String? {
        guard statusCode == 400 || statusCode == 401 else { return nil }
        return (try? JSONDecoder().decode(RefreshTokenErrorResponse.self, from: data))?.error
    }
}

private struct RefreshTokenResponse: Codable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

private struct RefreshTokenErrorResponse: Codable {
    let error: String
}

private extension Dictionary where Key == String, Value == String {
    func formURLEncoded() -> String {
        map { key, value in
            let escapedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let escapedValue = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(escapedKey)=\(escapedValue)"
        }.joined(separator: "&")
    }
}
