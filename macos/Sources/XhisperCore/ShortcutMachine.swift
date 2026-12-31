import Foundation

/// Turns presses of the shortcut into dictation actions.
///
/// Hold to talk: a press held past `holdThreshold` records until released.
/// Tap to toggle: a shorter press starts a recording that the next one stops.
/// The shortcut is a modifier key, so a press that turns out to be part of a
/// key combination (Option+E) must not start or stop anything: recording
/// starts at once but is discarded on such a chord, and a toggle stops at the
/// release rather than the press. Once a hold is past the threshold other
/// keys are ignored, so a stray one can't throw a long dictation away.
public struct ShortcutMachine: Sendable {
    public enum Action: Equatable, Sendable {
        case start
        /// The press became a hold
        case held
        case stop
        /// Discard the recording. Silent for a chord: the user didn't dictate.
        case cancel(silent: Bool)
    }

    enum State: Equatable {
        case idle
        case startPress(since: TimeInterval)
        case holding
        case toggled
        case stopPress
    }

    public static let holdThreshold: TimeInterval = 0.5
    public var holdToTalk: Bool
    private(set) var state = State.idle

    public init(holdToTalk: Bool = true) { self.holdToTalk = holdToTalk }

    public var isActive: Bool { state != .idle }

    public mutating func shortcutDown(at time: TimeInterval) -> Action? {
        switch state {
        case .idle:
            state = .startPress(since: time)
            return .start
        case .toggled:
            state = .stopPress
            return nil
        default:
            return nil
        }
    }

    public mutating func shortcutUp(at time: TimeInterval) -> Action? {
        switch state {
        case .startPress(let since):
            if holdToTalk, time - since >= Self.holdThreshold {
                state = .idle
                return .stop
            }
            state = .toggled
            return nil
        case .holding, .stopPress:
            state = .idle
            return .stop
        default:
            return nil
        }
    }

    /// Call `holdThreshold` after a press
    public mutating func thresholdPassed(at time: TimeInterval) -> Action? {
        // The tolerance allows for the timer firing marginally early
        guard holdToTalk, case .startPress(let since) = state, time - since >= Self.holdThreshold - 0.02 else {
            return nil
        }
        state = .holding
        return .held
    }

    /// Start as a tap would, without the shortcut: the next tap stops it
    public mutating func startToggled() -> Action? {
        guard state == .idle else { return nil }
        state = .toggled
        return .start
    }

    /// Another key or a mouse button went down
    public mutating func otherInput() -> Action? {
        switch state {
        case .startPress:
            state = .idle
            return .cancel(silent: true)
        case .stopPress:
            state = .toggled
            return nil
        default:
            return nil
        }
    }

    public mutating func escape() -> Action? {
        guard isActive else { return nil }
        state = .idle
        return .cancel(silent: false)
    }

    /// The recording ended some other way
    public mutating func reset() { state = .idle }
}
