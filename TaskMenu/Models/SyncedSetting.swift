import Foundation

/// The settings `AppState` keeps the same on the user's Macs while "Sync
/// settings with iCloud" is on. The raw value is the key in iCloud: never
/// change one, or Macs on different versions stop sharing it. A setting that
/// belongs to one Mac (its popover size, login item, open lists,
/// notifications) stays out.
enum SyncedSetting: String, CaseIterable, Sendable {
    case menuBarCounterMode
    case taskTextScale
    case reduceTransparency
    case notesPreviewEnabled
    case markdownNotesEnabled

    /// The current value, as a property list object two Macs can compare.
    @MainActor
    func value(in state: AppState) -> NSObject {
        switch self {
        case .menuBarCounterMode: state.menuBarCounterMode.rawValue as NSString
        case .taskTextScale: state.taskTextScale as NSNumber
        case .reduceTransparency: state.reduceTransparency as NSNumber
        case .notesPreviewEnabled: state.notesPreviewEnabled as NSNumber
        case .markdownNotesEnabled: state.markdownNotesEnabled as NSNumber
        }
    }

    /// Takes over a value from iCloud. One this version doesn't know, such as
    /// a counter added in a newer version, changes nothing.
    @MainActor
    func apply(_ stored: Any, to state: AppState) {
        guard (stored as? NSObject) != value(in: state) else { return }
        switch self {
        case .menuBarCounterMode:
            guard let mode = (stored as? String).flatMap(MenuBarCounterMode.init(rawValue:)) else { return }
            state.menuBarCounterMode = mode
        case .taskTextScale:
            guard let scale = stored as? Double, TaskTextSize.steps.contains(scale) else { return }
            state.setTextSize(scale)
        case .reduceTransparency:
            guard let isOn = stored as? Bool else { return }
            state.reduceTransparency = isOn
        case .notesPreviewEnabled:
            guard let isOn = stored as? Bool else { return }
            state.notesPreviewEnabled = isOn
        case .markdownNotesEnabled:
            guard let isOn = stored as? Bool else { return }
            state.markdownNotesEnabled = isOn
        }
    }
}
