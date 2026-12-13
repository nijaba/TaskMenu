import AppKit

/// Switches the app between menu-bar-only and a regular app with a Dock icon.
@MainActor
protocol ActivationPolicyControlling: AnyObject {
    @discardableResult
    func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool
}

extension NSApplication: ActivationPolicyControlling {}
