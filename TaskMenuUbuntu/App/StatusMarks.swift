import Adwaita

/// The icon at the start of the window's status line, and how far a sync is.
@MainActor
final class StatusMarks {
    enum Mark: Equatable {
        case problem
        case line(PendingEditPresentation.StatusLine.Kind)

        var iconName: String {
            switch self {
            case .problem, .line(.conflicts): "dialog-warning-symbolic"
            case .line(.offline): "network-offline-symbolic"
            case .line(.waiting): "document-open-recent-symbolic"
            case .line(.syncing): "emblem-synchronizing-symbolic"
            case .line(.synced): "object-select-symbolic"
            }
        }

        var style: CSSClass {
            switch self {
            case .problem: .error
            case .line(.conflicts): .warning
            case .line(.synced): .success
            case .line: .dimLabel
            }
        }

        /// Nil when no sync is running.
        var fraction: Double? {
            if case let .line(.syncing(fraction)) = self { fraction } else { nil }
        }
    }

    let icon = Image(icon: .custom("dialog-warning-symbolic"))
    let progress = ProgressBar().valign(.center)
    private var shown: Mark?

    init() {
        // Narrower than the desktop's own, to leave room for the text.
        progress.addCSSClass("sync-progress")
        progress.setAccessibleLabel("Sync progress")
        progress.visible = false
    }

    func show(_ mark: Mark) {
        guard mark != shown else { return }
        if let shown { icon.removeCSSClass(shown.style) }
        shown = mark
        icon.iconName = mark.iconName
        icon.addCSSClass(mark.style)
        progress.visible = mark.fraction != nil
        progress.fraction = mark.fraction ?? 0
    }
}
