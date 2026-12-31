import Adwaita

/// Asks what the settings sync needs to know: on a new device whether to use
/// it, and which of two views with the same name to keep.
@MainActor
final class SettingsSyncQuestions {
    private let state: AppState
    private unowned let window: ApplicationWindow
    private var observing: Observing?
    private var isAsking = false

    init(state: AppState, window: ApplicationWindow) {
        self.state = state
        self.window = window
        observing = Observing { [weak self] in self?.askIfNeeded() }
    }

    private func askIfNeeded() {
        let offer = SettingsSyncPresentation.offer(in: state)
        let clash = state.settingsSync.clashToAskAbout
        guard !isAsking, offer != nil || clash != nil else { return }
        isAsking = true
        Task {
            if let offer { await ask(offer) } else if let clash { await ask(about: clash) }
            isAsking = false
            // The next one, if any.
            askIfNeeded()
        }
    }

    private func ask(_ offer: SettingsSyncPresentation.Offer) async {
        let answer = await Questions.ask(
            offer.title, detail: offer.message,
            choices: [.init(id: "sync", title: offer.acceptTitle, appearance: .suggested)],
            cancelTitle: offer.declineTitle, over: window
        )
        state.settingsSync.answerOffer(syncing: answer == "sync")
    }

    private func ask(about clash: SettingsSyncViewClash) async {
        let question = SettingsSyncPresentation.question(about: clash, in: state)
        let all = Array(SettingsSyncViewClash.Choice.allCases)
        let answer = await Questions.ask(
            question.title, detail: question.message,
            choices: all.enumerated().map { .init(id: "\($0.offset)", title: question.buttonTitle($0.element)) },
            cancelTitle: question.laterTitle, over: window
        )
        if let index = Int(answer) {
            state.settingsSync.settle(clash, all[index])
        } else {
            state.settingsSync.askLater(about: clash)
        }
    }
}

/// Another account left changes that never reached Google: a sign-in waits
/// until it is known whether they may go.
@MainActor
final class OtherAccountQuestion {
    private let state: AppState
    private unowned let window: ApplicationWindow
    private var observing: Observing?
    private var isAsking = false

    init(state: AppState, window: ApplicationWindow) {
        self.state = state
        self.window = window
        observing = Observing { [weak self] in self?.askIfNeeded() }
    }

    private func askIfNeeded() {
        guard let edits = state.otherAccountEdits, !isAsking else { return }
        isAsking = true
        Task {
            // Not from inside the observation of the change.
            window.present()
            let answer = await Questions.ask(PendingEditPresentation.otherAccountAlert(for: edits), over: window)
            isAsking = false
            guard state.otherAccountEdits == edits else { return askIfNeeded() }
            state.resolveOtherAccountEdits(deleting: answer?.role == .destructive)
        }
    }
}
