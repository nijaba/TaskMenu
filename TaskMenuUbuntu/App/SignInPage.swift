import Adwaita
import AuthenticationServices
import Foundation

/// The first screen: sign in through the browser, or try the demo.
@MainActor
final class SignInPage {
    let widget: Widget
    private let state: AppState
    private let status = StatusPage(
        title: "TaskMenu",
        description: "Sign in with Google to access your tasks, or explore the demo with sample data."
    )
    private let signIn = Button(label: "Sign in with Google").cssClass(.suggestedAction).cssClass(.pill)
    private let cancel = Button(label: "Cancel").cssClass(.pill)
    private let demo = Button(label: "Explore the Demo").cssClass(.pill)
    private let message = Label("").cssClass(.dimLabel)
    private var observing: Observing?

    init(state: AppState) {
        self.state = state
        let canSignIn = InstalledConfig.shared.canSignIn
        let box = Box(orientation: .vertical, spacing: 12).halign(.center)
        box.appendAll([message, signIn, cancel, demo])
        message.wrap = true
        message.maxWidthChars = 40
        message.justify = .center
        status.child = box
        let scroll = ScrolledWindow(child: status)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        widget = ToolbarView(content: scroll, topBar: HeaderBar(title: ""))

        signIn.onClicked { state.signIn() }
        cancel.onClicked { ASWebAuthenticationSession.cancelCurrent() }
        demo.onClicked { state.enterDemoMode() }
        observing = Observing { [weak self] in
            guard let self else { return }
            let isWaiting = state.isLoading
            signIn.visible = !isWaiting
            signIn.sensitive = canSignIn
            demo.visible = !isWaiting
            cancel.visible = isWaiting
            message.text = isWaiting
                ? "Finish signing in in your browser."
                : state.errorMessage ?? (canSignIn ? "" : "Google sign-in is not set up: Config.xcconfig is missing. See TaskMenuUbuntu/README.md.")
            message.visible = !message.text.isEmpty
        }
    }
}
