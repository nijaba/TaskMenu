import Foundation

struct TaskList: Codable, Identifiable, Sendable, Equatable {
    let id: String
    var title: String
    let selfLink: String?
    let updated: String?
    /// The Google account this list belongs to (its stable account ID), set
    /// by `AppState` when the list is fetched. Not part of Google's JSON.
    var accountID: String? = nil
}

struct TaskListCollection: Codable, Sendable {
    let kind: String?
    let etag: String?
    let items: [TaskList]?
    let nextPageToken: String?
}
