import AuthenticationServices
import Foundation
import Glibc

/// Signs in with a "desktop app" client of Google's: the browser brings the
/// answer to this computer itself (127.0.0.1), on a port that is open only
/// while a sign-in waits.
@MainActor
final class LoopbackWebAuthenticator: WebAuthenticating {
    /// Runs once the browser has brought the answer. Set by the app at launch.
    static var answered: @MainActor () -> Void = {}

    private let browser = ASWebAuthenticationSessionAuthenticator()
    private var listener: LoopbackListener?

    func redirectURI() throws -> String? {
        listener?.stop()
        let listener = try LoopbackListener()
        self.listener = listener
        return "http://127.0.0.1:\(listener.port)\(Constants.googleRedirectPath)"
    }

    func authenticate(
        url: URL,
        callbackScheme: String,
        presentationContextProvider: any ASWebAuthenticationPresentationContextProviding
    ) async throws -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "state" }?.value
        guard let listener, let state else { throw GoogleAuthError.unableToStartAuthenticationSession }
        defer { listener.stop() }
        listener.start(path: Constants.googleRedirectPath, state: state) { answer in
            Task { @MainActor in
                if ASWebAuthenticationSession.handleCallback(answer) { Self.answered() }
            }
        }
        return try await browser.authenticate(
            url: url, callbackScheme: callbackScheme, presentationContextProvider: presentationContextProvider
        )
    }
}

/// A web server for one answer. It tells every request apart from Google's
/// answer by the sign-in's own `state`, which no other page knows.
final class LoopbackListener: @unchecked Sendable {
    let port: UInt16
    private let socket: Int32
    private let lock = NSLock()
    private var isStarted = false
    private var isStopped = false

    init() throws {
        let socket = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue), 0)
        guard socket >= 0 else { throw GoogleAuthError.unableToStartAuthenticationSession }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isOpen = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bind(socket, address, length) == 0 && listen(socket, 8) == 0 && getsockname(socket, address, &length) == 0
            }
        }
        guard isOpen else {
            close(socket)
            throw GoogleAuthError.unableToStartAuthenticationSession
        }
        self.socket = socket
        port = UInt16(bigEndian: address.sin_port)
    }

    /// Calls `onAnswer` at most once, on its own thread.
    func start(path: String, state: String, onAnswer: @escaping @Sendable (URL) -> Void) {
        let starts = lock.withLock {
            guard !isStarted, !isStopped else { return false }
            isStarted = true
            return true
        }
        guard starts else { return }
        Thread.detachNewThread { [self] in
            defer { close(socket) }
            while !lock.withLock({ isStopped }) {
                var waiting = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
                guard poll(&waiting, 1, 200) > 0 else { continue }
                let connection = accept(socket, nil, nil)
                guard connection >= 0 else { continue }
                let answer = Self.answer(in: Self.request(from: connection), port: port, path: path, state: state)
                Self.reply(to: connection, isAnswer: answer != nil)
                close(connection)
                if let answer { return onAnswer(answer) }
            }
        }
    }

    func stop() {
        let wasStarted = lock.withLock {
            defer { isStopped = true }
            return isStarted || isStopped
        }
        // Else its thread closes it.
        if !wasStarted { close(socket) }
    }

    /// The address in the first line of a browser's request, if it is the answer.
    static func answer(in request: String, port: UInt16, path: String, state: String) -> URL? {
        let parts = request.prefix { !$0.isNewline }.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/"),
              let components = URLComponents(string: "http://127.0.0.1:\(port)\(parts[1])"), components.path == path,
              components.queryItems?.first(where: { $0.name == "state" })?.value == state
        else { return nil }
        return components.url
    }

    /// Up to the end of its headers. A connection the browser opened in
    /// advance says nothing and is given up after a second.
    private static func request(from connection: Int32) -> String {
        var patience = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while bytes.count < 16384 {
            let count = recv(connection, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            bytes += buffer[..<count]
            if bytes.suffix(count + 3).contains(UInt8(ascii: "\n")), String(decoding: bytes, as: UTF8.self).contains("\r\n\r\n") { break }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func reply(to connection: Int32, isAnswer: Bool) {
        let text = isAnswer ? "You can close this page and go back to TaskMenu." : "Nothing here."
        let page = """
            <!doctype html><html lang="en"><meta charset="utf-8"><title>TaskMenu</title>\
            <body style="font: 18px system-ui; text-align: center; margin-top: 20vh; color-scheme: light dark">\(text)
            """
        let reply = "HTTP/1.1 \(isAnswer ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "Connection: close\r\n\r\n\(page)"
        _ = reply.withCString { send(connection, $0, strlen($0), Int32(MSG_NOSIGNAL)) }
    }
}
