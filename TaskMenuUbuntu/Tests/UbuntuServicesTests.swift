import AuthenticationServices
import CryptoKit
import Security
import XCTest
@testable import TaskMenu

final class UbuntuServicesTests: XCTestCase {
    func testSHA256MatchesTheStandardExample() {
        let digest = SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hash(data: Data()).prefix(4), [0xe3, 0xb0, 0xc4, 0x42])
    }

    func testConfigReadsXcconfigLines() {
        let values = InstalledConfig.parse("""
        // comment
        GOOGLE_CLIENT_ID = 1-a.apps.googleusercontent.com // mine
        GOOGLE_REDIRECT_SCHEME=com.googleusercontent.apps.1-a
        """)
        XCTAssertEqual(values["GOOGLE_CLIENT_ID"], "1-a.apps.googleusercontent.com")
        XCTAssertEqual(values["GOOGLE_REDIRECT_SCHEME"], "com.googleusercontent.apps.1-a")
        XCTAssertEqual(values.count, 2)
    }

    func testConfigTakesTheFirstFileAndIgnoresTheExampleValues() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let example = folder.appendingPathComponent("example")
        try "GOOGLE_CLIENT_ID = your-client-id.apps.googleusercontent.com\n".write(to: example, atomically: true, encoding: .utf8)
        let real = folder.appendingPathComponent("real")
        try "GOOGLE_CLIENT_ID = 1-a.apps.googleusercontent.com\n".write(to: real, atomically: true, encoding: .utf8)
        let missing = folder.appendingPathComponent("missing")

        XCTAssertTrue(InstalledConfig(files: [missing, real, example]).canSignIn)
        XCTAssertFalse(InstalledConfig(files: [example, real]).canSignIn)
        XCTAssertFalse(InstalledConfig(files: [missing]).canSignIn)
    }

    func testLaunchOptionsKeepOnlyTheLinkForGTK() {
        let options = LaunchOptions(arguments: ["taskmenu", "--testing-window", "--size", "200x150", "scheme:/path?code=1"])
        XCTAssertTrue(options.isTesting)
        XCTAssertEqual(options.size, .init(width: 200, height: 150))
        XCTAssertEqual(options.applicationArguments, ["taskmenu", "scheme:/path?code=1"])
    }

    func testBrowserAnswersOnlyTheSignInThatWaitsForIt() async throws {
        let answer = URL(string: "com.example.app:/oauth2redirect?code=1")!
        let result = AsyncStream<URL?>.makeStream()
        await MainActor.run {
            ASWebAuthenticationSession.openPage = { _ in true }
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(answer))
            let session = ASWebAuthenticationSession(
                url: URL(string: "https://example.com")!, callback: .customScheme("com.example.app")
            ) { url, _ in result.continuation.yield(url) }
            XCTAssertTrue(session.start())
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(URL(string: "other:/oauth2redirect")!))
            XCTAssertTrue(ASWebAuthenticationSession.handleCallback(answer))
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(answer))
        }
        var results = result.stream.makeAsyncIterator()
        let received = await results.next()
        XCTAssertEqual(received, answer)
    }

    /// Needs a running, unlocked password store: set `TASKMENU_TEST_SECRETS=1`.
    func testPasswordStoreKeepsReplacesAndDeletes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TASKMENU_TEST_SECRETS"] == "1")
        let service = "dev.nijaba.TaskMenu.test.\(UUID().uuidString)"
        XCTAssertEqual(SecretStore.read(service: service, key: "a").status, errSecItemNotFound)
        XCTAssertEqual(SecretStore.save(service: service, key: "a", text: "first é"), errSecSuccess)
        XCTAssertEqual(SecretStore.save(service: service, key: "a", text: "second"), errSecSuccess)
        XCTAssertEqual(SecretStore.save(service: service, key: "b", text: "other"), errSecSuccess)
        XCTAssertEqual(SecretStore.read(service: service, key: "a").text, "second")
        XCTAssertEqual(SecretStore.delete(service: service, key: "a"), errSecSuccess)
        XCTAssertEqual(SecretStore.read(service: service, key: "a").status, errSecItemNotFound)
        XCTAssertEqual(SecretStore.read(service: service, key: "b").text, "other")
        XCTAssertEqual(SecretStore.delete(service: service, key: "b"), errSecSuccess)
        XCTAssertNil(SecretStore.saveFailure)
    }

    func testTitlesShowTheirLinksAndEscapeTheRest() {
        XCTAssertEqual(
            NotesMarkup.linked("R&D <b> https://example.com/a?b=1&c=2"),
            "R&amp;D &lt;b&gt; <a href=\"https://example.com/a?b=1&amp;c=2\">https://example.com/a?b=1&amp;c=2</a>"
        )
    }

    func testNotesAreDrawnWithoutTheirMarkers() {
        let blocks = NotesMarkup.blocks(in: "# Plan\n\n\n**Bold _both_** & [doc](https://example.com)\n- [x] done\n```\na < b\nc\n```\n")
        XCTAssertEqual(blocks.map(\.markup), [
            "Plan", "", "<b>Bold </b><b><i>both</i></b> &amp; <a href=\"https://example.com\">doc</a>", "done", "a &lt; b\nc",
        ])
        XCTAssertEqual(NotesMarkup.preview(of: "# Plan\n- [x] a\n- [ ] b"), "<b>Plan</b> · ✓ 1/2 done")
    }

    @MainActor
    func testPlacesInTheNotesCountCharactersTheTextFieldsWay() async {
        let text = "a😀é"
        XCTAssertEqual(NotesEditor.utf16Offset(2, in: text), 3)
        XCTAssertEqual(NotesEditor.scalarOffset(3, in: text), 2)
    }
}
