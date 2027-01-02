import XCTest
@testable import TaskMenu

/// macOS can keep an old widget process after TaskMenu is replaced, and refuse
/// all it draws. The process has to notice, and quit.
final class TaskWidgetReplacedBuildTests: XCTestCase {
    private var bundleURL: URL!

    override func setUpWithError() throws {
        bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("replaced-build-\(UUID().uuidString).appex")
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("Contents"), withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: bundleURL)
    }

    private func install(version: String, build: String) throws {
        let plist = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
    }

    private func makeGuard(quit: @escaping @Sendable () -> Void) -> TaskWidgetReplacementGuard {
        TaskWidgetReplacementGuard(
            running: TaskWidgetBuild(version: "1.9.0", build: "4"), bundleURL: bundleURL, quit: quit
        )
    }

    func testQuitsOnceAnotherBuildIsInstalled() async throws {
        let quits = Counter()
        let replacement = makeGuard { quits.add() }

        try install(version: "1.9.0", build: "4")
        await replacement.quitIfReplaced()
        XCTAssertEqual(quits.count, 0, "the same build must keep running")

        try install(version: "1.9.0", build: "5")
        await replacement.quitIfReplaced()
        XCTAssertEqual(quits.count, 1)
    }

    func testQuitsWhenOnlyTheVersionDiffers() async throws {
        let quits = Counter()
        try install(version: "1.8.0", build: "4")
        await makeGuard { quits.add() }.quitIfReplaced()
        XCTAssertEqual(quits.count, 1)
    }

    /// Halfway through a replacement, or after TaskMenu was deleted.
    func testKeepsRunningWhenTheInstalledBuildCannotBeRead() async throws {
        let quits = Counter()
        let replacement = makeGuard { quits.add() }

        await replacement.quitIfReplaced()
        try Data("<plist".utf8).write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        await replacement.quitIfReplaced()

        XCTAssertEqual(quits.count, 0)
    }

    func testNeverQuitsWhileATickIsBeingSaved() async throws {
        let quits = Counter()
        let replacement = makeGuard { quits.add() }
        try install(version: "2.0.0", build: "5")

        await replacement.whileTicking {
            await replacement.quitIfReplaced()
            XCTAssertEqual(quits.count, 0, "the tick would be lost")
        }
        await replacement.quitIfReplaced()

        XCTAssertEqual(quits.count, 1)
    }

    func testAFailedTickNoLongerHoldsTheProcess() async throws {
        struct Failure: Error {}
        let quits = Counter()
        let replacement = makeGuard { quits.add() }
        try install(version: "2.0.0", build: "5")

        do {
            try await replacement.whileTicking { throw Failure() }
            XCTFail("the error must reach the caller")
        } catch is Failure {}
        await replacement.quitIfReplaced()

        XCTAssertEqual(quits.count, 1)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
