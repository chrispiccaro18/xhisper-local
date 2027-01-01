import AppKit
import XhisperCore

/// Watches the keyboard for the dictation shortcut through an event tap,
/// which needs the Accessibility permission. The tap is an active one, so
/// that Escape can be kept from the focused app when it cancels a dictation.
/// It runs on its own thread: the whole system's typing waits for its
/// callback, so it must never wait for the main thread.
final class ShortcutMonitor: @unchecked Sendable {
    struct Key {
        let code: Int64
        /// The key's device-dependent bit in the event flags
        let flag: UInt64

        static let all: [String: Key] = [
            "right-option": Key(code: 61, flag: 0x40),
            "right-command": Key(code: 54, flag: 0x10),
            "right-control": Key(code: 62, flag: 0x2000),
            "right-shift": Key(code: 60, flag: 0x04),
            "fn": Key(code: 63, flag: CGEventFlags.maskSecondaryFn.rawValue),
        ]
        static let fallback = Key(code: 61, flag: 0x40)
    }

    /// Marks the app's own key events, which the monitor must ignore
    static let ownEventTag: Int64 = 0x7868_6973

    private static let modifierBits: UInt64 = 0x207F
    private static let escapeCode: Int64 = 53

    private let onAction: @MainActor (ShortcutMachine.Action) -> Void
    private let lock = NSLock()
    private var machine: ShortcutMachine
    private var key: Key
    private var swallowingEscape = false
    private var inputs = 0
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?

    init(key: Key, holdToTalk: Bool, onAction: @escaping @MainActor (ShortcutMachine.Action) -> Void) {
        self.key = key
        self.machine = ShortcutMachine(holdToTalk: holdToTalk)
        self.onAction = onAction
    }

    var isRunning: Bool { lock.withLock { tap != nil } }

    /// How many key presses and clicks there have been, the shortcut's aside:
    /// if it's unchanged, so is the cursor's place
    var inputCount: Int { lock.withLock { inputs } }

    func configure(key: Key, holdToTalk: Bool) {
        lock.withLock {
            self.key = key
            machine.holdToTalk = holdToTalk
        }
    }

    /// The recording ended without the shortcut
    func reset() { lock.withLock { machine.reset() } }

    /// Start as a tap would. Does nothing during a dictation, or while the
    /// shortcut isn't being watched, as nothing could stop it then.
    func startDictation() {
        lock.withLock {
            guard tap != nil else { return }
            send(machine.startToggled())
        }
    }

    /// False if the tap can't be created: no Accessibility permission
    func start() -> Bool {
        guard !isRunning else { return true }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                let monitor = Unmanaged<ShortcutMonitor>.fromOpaque(info!).takeUnretainedValue()
                return monitor.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            // Retained for good: there is one monitor for the app's lifetime
            userInfo: Unmanaged.passRetained(self).toOpaque())
        else { return false }
        lock.withLock { self.tap = tap }
        let thread = Thread { [self] in
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            lock.withLock { runLoop = CFRunLoopGetCurrent() }
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "xhisper.shortcut"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    /// Called when the permission is revoked: an active tap left behind
    /// without it can block input.
    func stop() {
        lock.withLock {
            guard let tap else { return }
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            if let runLoop { CFRunLoopStop(runLoop) }
            self.tap = nil
            runLoop = nil
            machine.reset()
        }
    }

    /// Whether to keep the event from the focused app
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        lock.withLock {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return false
            }
            if event.getIntegerValueField(.eventSourceUserData) == Self.ownEventTag { return false }
            if type != .flagsChanged { inputs += 1 }
            let now = ProcessInfo.processInfo.systemUptime
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            switch type {
            case .flagsChanged where code == key.code:
                let flags = event.flags.rawValue
                if flags & key.flag == 0 {
                    send(machine.shortcutUp(at: now))
                } else if flags & Self.modifierBits & ~key.flag == 0 {
                    send(machine.shortcutDown(at: now))
                    DispatchQueue.global(qos: .userInteractive)
                        .asyncAfter(deadline: .now() + ShortcutMachine.holdThreshold) { [weak self] in
                            guard let self else { return }
                            lock.withLock {
                                self.send(self.machine.thresholdPassed(at: ProcessInfo.processInfo.systemUptime))
                            }
                        }
                }
                return false
            case .keyDown where code == Self.escapeCode:
                if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return swallowingEscape }
                let action = machine.escape()
                swallowingEscape = action != nil
                send(action)
                return swallowingEscape
            default:
                send(machine.otherInput())
                return false
            }
        }
    }

    /// Called with the lock held, which keeps the actions in order
    private func send(_ action: ShortcutMachine.Action?) {
        guard let action else { return }
        DispatchQueue.main.async { [onAction] in
            MainActor.assumeIsolated { onAction(action) }
        }
    }
}
