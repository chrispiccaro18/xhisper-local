import CoreAudio
import Foundation

/// Mutes the sound output while recordings run, and afterwards undoes only
/// that: an output that was already muted, or that the user unmutes
/// meanwhile, is left as it is.
@MainActor
final class OutputMuter {
    /// The muted device's UID, kept in case the app dies before unmuting it
    private static let key = "mutedOutputDevice"
    private let defaults: UserDefaults
    private var users: Set<ObjectIdentifier> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restore()
    }

    func mute(for user: AnyObject) {
        users.insert(ObjectIdentifier(user))
        guard users.count == 1, defaults.string(forKey: Self.key) == nil else { return }
        guard let device = Self.defaultOutput(), let uid = Self.uid(of: device) else { return }
        guard let muted = Self.isMuted(device) else { return Log.write("the sound output can't be muted") }
        guard !muted else { return }
        defaults.set(uid, forKey: Self.key)
        if !Self.setMuted(device, true) {
            defaults.removeObject(forKey: Self.key)
            Log.write("muting the sound output failed")
        }
    }

    /// Whether some app has the sound output running: something may be playing
    static var outputIsRunning: Bool {
        guard let device = defaultOutput() else { return false }
        var address = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    func unmute(for user: AnyObject) {
        guard users.remove(ObjectIdentifier(user)) != nil, users.isEmpty else { return }
        restore()
    }

    func restore() {
        guard let uid = defaults.string(forKey: Self.key) else { return }
        defaults.removeObject(forKey: Self.key)
        // Gone if it was unplugged
        guard let device = Self.devices().first(where: { Self.uid(of: $0) == uid }) else { return }
        if Self.isMuted(device) == true, !Self.setMuted(device, false) { Log.write("unmuting the sound output failed") }
    }

    // MARK: - Core Audio

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultOutput() -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func devices() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    private static func uid(of device: AudioDeviceID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    /// nil if the device has no mute control, as most monitors
    static func isMuted(_ device: AudioDeviceID) -> Bool? {
        var address = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    private static func setMuted(_ device: AudioDeviceID, _ muted: Bool) -> Bool {
        var address = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
