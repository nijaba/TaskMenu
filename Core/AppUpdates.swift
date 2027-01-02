import Foundation
import Observation

struct AppUpdateRelease: Equatable, Sendable {
    let version: String
    let displayVersion: String
    let releaseURL: URL
    let publishedAt: Date?
}

protocol UpdateChecking: Sendable {
    func latestUpdate(currentVersion: String) async throws -> AppUpdateRelease?
}

enum UpdateCheckError: LocalizedError, Sendable {
    case invalidResponse
    case serverError(Int)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "GitHub returned an invalid response."
        case .serverError(let statusCode):
            return "GitHub returned status \(statusCode)."
        case .decodingFailed:
            return "Failed to parse GitHub release information."
        }
    }
}

struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionString: Substring
        if trimmed.first == "v" || trimmed.first == "V" {
            versionString = trimmed.dropFirst()
        } else {
            versionString = Substring(trimmed)
        }

        let parts = versionString.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]),
              major >= 0,
              minor >= 0,
              patch >= 0 else {
            return nil
        }

        self.major = major
        self.minor = minor
        self.patch = patch
    }

    var description: String {
        "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Reports "no update" without touching the network, for `--testing-window`.
struct DisabledUpdateChecker: UpdateChecking {
    func latestUpdate(currentVersion: String) async throws -> AppUpdateRelease? {
        nil
    }
}

/// The updates of the Ubuntu app: what Sparkle does for the Mac's download.
/// It only looks for a newer version and offers its page. Named like the Mac's
/// so that the shared settings find it.
@MainActor
@Observable
final class SoftwareUpdateService {
    /// `AppStateFactory` puts the real one here; until then nothing is asked.
    static var shared = SoftwareUpdateService(checker: DisabledUpdateChecker(), defaults: .standard)

    nonisolated static let checkInterval: TimeInterval = 24 * 60 * 60

    private enum Keys {
        static let automatic = Constants.UserDefaults.sparkleAutomaticChecksKey
        /// Until 1.9 the setting had this name, on the Mac too.
        static let formerAutomatic = "automaticUpdateChecksEnabled"
        static let lastCheck = "lastUpdateCheckDate"
        static let lastAlerted = "lastAlertedUpdateVersion"
    }

    /// Once a day. On by default.
    var automaticallyChecksForUpdates: Bool {
        didSet { defaults.set(automaticallyChecksForUpdates, forKey: Keys.automatic) }
    }

    private(set) var lastCheckDate: Date? {
        didSet { defaults.set(lastCheckDate, forKey: Keys.lastCheck) }
    }

    private(set) var available: AppUpdateRelease?
    private(set) var isChecking = false
    private(set) var errorMessage: String?
    @ObservationIgnored let currentVersion: String
    @ObservationIgnored private let checker: any UpdateChecking
    @ObservationIgnored private let defaults: UserDefaults

    init(checker: any UpdateChecking, defaults: UserDefaults, currentVersion: String = "dev") {
        self.checker = checker
        self.defaults = defaults
        self.currentVersion = currentVersion
        if defaults.object(forKey: Keys.automatic) == nil, defaults.object(forKey: Keys.formerAutomatic) as? Bool == false {
            defaults.set(false, forKey: Keys.automatic)
        }
        defaults.removeObject(forKey: Keys.formerAutomatic)
        automaticallyChecksForUpdates = defaults.object(forKey: Keys.automatic) as? Bool ?? true
        lastCheckDate = defaults.object(forKey: Keys.lastCheck) as? Date
    }

    func checkNow() async { _ = await check() }

    /// A version to offer, once a day at most and not one that was skipped.
    func checkIfNeeded(now: Date = Date()) async -> AppUpdateRelease? {
        guard automaticallyChecksForUpdates,
              lastCheckDate.map({ now.timeIntervalSince($0) >= Self.checkInterval }) ?? true,
              let release = await check(), release.version != defaults.string(forKey: Keys.lastAlerted)
        else { return nil }
        return release
    }

    /// It was opened or skipped: don't offer it again.
    func markAnswered(_ release: AppUpdateRelease) {
        defaults.set(release.version, forKey: Keys.lastAlerted)
    }

    private func check() async -> AppUpdateRelease? {
        guard !isChecking else { return available }
        isChecking = true
        defer {
            isChecking = false
            lastCheckDate = Date()
        }
        do {
            available = try await checker.latestUpdate(currentVersion: currentVersion)
            errorMessage = nil
            return available
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }
}
