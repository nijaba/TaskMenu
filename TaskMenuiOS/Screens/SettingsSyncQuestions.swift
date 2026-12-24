import SwiftUI

extension View {
    /// Asks what the settings sync needs to know: on a new device whether to
    /// use it, and which of two views with the same name to keep.
    /// `isBlocked`: a sheet is open, which has these questions itself.
    func asksAboutSettingsSync(_ state: AppState, isBlocked: Bool = false) -> some View {
        modifier(SettingsSyncQuestions(state: state, isBlocked: isBlocked))
    }
}

private struct SettingsSyncQuestions: ViewModifier {
    let state: AppState
    let isBlocked: Bool
    @State private var clash: SettingsSyncViewClash?

    private var nextClash: SettingsSyncViewClash? { isBlocked ? nil : state.settingsSync.clashToAskAbout }

    func body(content: Content) -> some View {
        let offer = SettingsSyncPresentation.offer(in: state)
        let question = clash.map { SettingsSyncPresentation.question(about: $0, in: state) }
        content
            .alert(
                offer?.title ?? "",
                // Only the buttons answer.
                isPresented: Binding { offer != nil && !isBlocked } set: { _ in },
                presenting: offer
            ) { offer in
                Button(offer.acceptTitle) { state.settingsSync.answerOffer(syncing: true) }
                    .keyboardShortcut(.defaultAction)
                Button(offer.declineTitle, role: .cancel) { state.settingsSync.answerOffer(syncing: false) }
            } message: { offer in
                Text(offer.message)
            }
            .task(id: nextClash) {
                // The alert before this one has to be gone first.
                if nextClash != nil { try? await Task.sleep(for: .milliseconds(500)) }
                if !Task.isCancelled { clash = nextClash }
            }
            .alert(
                question?.title ?? "",
                isPresented: Binding { clash != nil } set: { if !$0 { clash = nil } },
                presenting: clash
            ) { clash in
                ForEach(SettingsSyncViewClash.Choice.allCases, id: \.self) { choice in
                    Button(question?.buttonTitle(choice) ?? "") { state.settingsSync.settle(clash, choice) }
                }
                Button(question?.laterTitle ?? "", role: .cancel) { state.settingsSync.askLater(about: clash) }
            } message: { _ in
                Text(question?.message ?? "")
            }
    }
}
