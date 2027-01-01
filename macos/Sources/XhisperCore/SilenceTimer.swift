import Foundation

/// Tells when a recording has gone `limit` seconds without speech, counting
/// from its start or the last speech. For recordings left on by accident.
public struct SilenceTimer: Sendable {
    public let limit: TimeInterval
    public private(set) var silence: TimeInterval = 0

    /// A limit of 0 or less never expires
    public init(limit: TimeInterval) { self.limit = limit }

    public var expired: Bool { limit > 0 && silence >= limit }

    /// Adds consecutive stretches of audio, each with speech or without
    public mutating func add(_ speech: [Bool], seconds: TimeInterval) {
        for hasSpeech in speech { silence = hasSpeech ? 0 : silence + seconds }
    }
}
