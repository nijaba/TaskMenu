import Foundation

public enum OSLogPrivacy: Sendable { case `public`, `private`, auto }

public struct OSLogMessage: ExpressibleByStringInterpolation, Sendable {
    public struct StringInterpolation: StringInterpolationProtocol {
        var text = ""
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { text += literal }
        /// Like Apple's: a value not marked public stays out of the log.
        public mutating func appendInterpolation<Value>(_ value: Value, privacy: OSLogPrivacy = .auto) {
            if case .public = privacy { text += "\(value)" } else { text += "<private>" }
        }
    }

    let text: String
    public init(stringLiteral value: String) { text = value }
    public init(stringInterpolation: StringInterpolation) { text = stringInterpolation.text }
}

/// Errors and notices go to standard error, which the desktop collects in the journal.
public struct Logger: Sendable {
    private let category: String
    public init(subsystem: String, category: String) { self.category = category }
    public func error(_ message: OSLogMessage) {
        FileHandle.standardError.write(Data("TaskMenu \(category): \(message.text)\n".utf8))
    }
    public func notice(_ message: OSLogMessage) { error(message) }
    public func info(_ message: OSLogMessage) {}
    public func debug(_ message: OSLogMessage) {}
}
