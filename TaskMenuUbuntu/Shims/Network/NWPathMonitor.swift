import CLinuxServices
import Dispatch
import Foundation

public struct NWPath: Sendable {
    public enum Status: Sendable { case satisfied, unsatisfied, requiresConnection }
    public let status: Status
}

/// Network's path monitor, over GLib's, which follows NetworkManager. Start
/// it on the main thread: GLib reports changes on the app's main loop.
public final class NWPathMonitor: @unchecked Sendable {
    public var pathUpdateHandler: (@Sendable (NWPath) -> Void)?
    private var queue: DispatchQueue?
    private var signal: gulong = 0

    public init() {}

    public func start(queue: DispatchQueue) {
        self.queue = queue
        let monitor = g_network_monitor_get_default()
        let changed: @convention(c) (OpaquePointer?, gboolean, UnsafeMutableRawPointer?) -> Void = { _, _, data in
            guard let data else { return }
            Unmanaged<NWPathMonitor>.fromOpaque(data).takeUnretainedValue().report()
        }
        // The signal keeps the monitor alive until `cancel`.
        signal = g_signal_connect_data(
            UnsafeMutableRawPointer(monitor), "network-changed", unsafeBitCast(changed, to: GCallback.self),
            Unmanaged.passRetained(self).toOpaque(),
            { data, _ in data.map { Unmanaged<NWPathMonitor>.fromOpaque($0).release() } },
            GConnectFlags(rawValue: 0)
        )
        report()
    }

    public func cancel() {
        pathUpdateHandler = nil
        guard signal != 0 else { return }
        g_signal_handler_disconnect(UnsafeMutableRawPointer(g_network_monitor_get_default()), signal)
        signal = 0
    }

    private func report() {
        guard let handler = pathUpdateHandler, let queue else { return }
        let isAvailable = g_network_monitor_get_network_available(g_network_monitor_get_default()) != 0
        queue.async { handler(NWPath(status: isAvailable ? .satisfied : .unsatisfied)) }
    }
}
