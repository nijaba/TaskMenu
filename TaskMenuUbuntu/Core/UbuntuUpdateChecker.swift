import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Looks on GitHub for a newer release with an Ubuntu package. Unlike the
/// Mac's checker it passes over releases without one: those are for the Mac.
struct UbuntuUpdateChecker: UpdateChecking {
    static let releasesURL = URL(string: "https://api.github.com/repos/nijaba/TaskMenu/releases?per_page=30")!
    static let packagePrefix = "taskmenu-ubuntu-"

    private let load: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    init(load: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }) {
        self.load = load
    }

    func latestUpdate(currentVersion: String) async throws -> AppUpdateRelease? {
        // A build without a version is one under development.
        guard let current = SemanticVersion(currentVersion) else { return nil }
        var request = URLRequest(url: Self.releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TaskMenu", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await load(request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw UpdateCheckError.invalidResponse }
        guard (200...299).contains(status) else { throw UpdateCheckError.serverError(status) }

        let releases: [Release]
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            decoder.dateDecodingStrategy = .iso8601
            releases = try decoder.decode([Release].self, from: data)
        } catch {
            throw UpdateCheckError.decodingFailed(error.localizedDescription)
        }
        let newest = releases
            .filter { !$0.draft && !$0.prerelease && $0.assets.contains { $0.name.hasPrefix(Self.packagePrefix) } }
            .compactMap { release in SemanticVersion(release.tagName).map { (version: $0, release: release) } }
            .max { $0.version < $1.version }
        guard let newest, newest.version > current else { return nil }
        let name = newest.release.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AppUpdateRelease(
            version: newest.version.description,
            displayVersion: name.isEmpty ? newest.release.tagName : name,
            releaseURL: newest.release.htmlUrl,
            publishedAt: newest.release.publishedAt
        )
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String }

        let tagName: String
        let htmlUrl: URL
        let name: String?
        let draft: Bool
        let prerelease: Bool
        let publishedAt: Date?
        let assets: [Asset]
    }
}

/// Always finds one, for `--testing-window --update`.
struct TestingUpdateChecker: UpdateChecking {
    func latestUpdate(currentVersion: String) async throws -> AppUpdateRelease? {
        AppUpdateRelease(
            version: "9.9.9", displayVersion: "TaskMenu 9.9.9",
            releaseURL: URL(string: "https://example.com/")!, publishedAt: nil
        )
    }
}
