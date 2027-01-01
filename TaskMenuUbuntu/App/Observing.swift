import Observation

/// Runs `apply` now and again each time something it read has changed. All
/// changes of one turn of the main actor give one more run.
@MainActor
final class Observing {
    private let apply: @MainActor () -> Void
    private var isStopped = false

    init(_ apply: @escaping @MainActor () -> Void) {
        self.apply = apply
        run()
    }

    func stop() { isStopped = true }

    private func run() {
        guard !isStopped else { return }
        withObservationTracking(apply) { [weak self] in
            Task { @MainActor in self?.run() }
        }
    }
}
