import AVFoundation
import XhisperCore

/// The short sounds when a recording starts and stops. Made here rather than
/// system sounds, as the start's has to be over before the output is muted,
/// at about the time the microphone starts.
@MainActor
final class Sounds: NSObject, AVAudioPlayerDelegate {
    static let duration = 0.09

    /// A sound's value at a time in seconds, -1...1
    typealias Wave = (Double) -> Double

    struct Option {
        let name: String
        let start: Wave
        let stop: Wave
    }

    static let options = [
        Option(name: "glide", start: glide(620, 930), stop: glide(930, 620)),
        Option(name: "low", start: glide(300, 420), stop: glide(420, 300)),
        Option(name: "bubble", start: glide(280, 1100), stop: glide(1100, 280)),
        Option(name: "notes", start: notes(659, 988), stop: notes(988, 659)),
        Option(name: "marimba", start: struck(587, overtone: 4, decay: 28), stop: struck(392, overtone: 4, decay: 28)),
        Option(name: "glass", start: struck(1568, overtone: 2.76, decay: 32), stop: struck(1175, overtone: 2.76, decay: 32)),
        Option(name: "tick", start: struck(1400, overtone: 2.1, decay: 160), stop: struck(800, overtone: 2.1, decay: 160)),
    ]

    private static func glide(_ from: Double, _ to: Double) -> Wave {
        { t in
            let position = t / duration
            let cycles = from * t + (to - from) * t * position / 2
            return sin(2 * .pi * cycles) * pow(sin(.pi * position), 2)
        }
    }

    /// Two notes, one after the other
    private static func notes(_ first: Double, _ second: Double) -> Wave {
        { t in
            let half = duration / 2
            let position = t.truncatingRemainder(dividingBy: half) / half
            return sin(2 * .pi * (t < half ? first : second) * t) * pow(sin(.pi * position), 0.8)
        }
    }

    /// Something struck: a quick attack that dies away
    private static func struck(_ pitch: Double, overtone: Double, decay: Double) -> Wave {
        { t in
            let envelope = min(1, t / 0.002) * exp(-decay * t) * min(1, (duration - t) / 0.01)
            return (sin(2 * .pi * pitch * t) + 0.35 * sin(2 * .pi * pitch * overtone * t) * exp(-decay * t)) * envelope
        }
    }

    private let start: AVAudioPlayer?
    private let stop: AVAudioPlayer?
    private var onStartFinished: (() -> Void)?

    /// nil for "off". An unknown name gives the default.
    init?(_ name: String) {
        guard name != "off" else { return nil }
        let option = Self.options.first { $0.name == name } ?? Self.options.first { $0.name == Config().sounds }!
        start = try? AVAudioPlayer(data: Self.wav(option.start))
        stop = try? AVAudioPlayer(data: Self.wav(option.stop))
        super.init()
        start?.delegate = self
        start?.prepareToPlay()
        stop?.prepareToPlay()
    }

    /// `then` runs when the sound is over, or right away if it can't play
    func playStart(then: @escaping () -> Void) {
        onStartFinished = then
        start?.currentTime = 0
        if start?.play() != true { finishStart() }
    }

    func playStop() {
        stop?.currentTime = 0
        stop?.play()
    }

    private func finishStart() {
        onStartFinished?()
        onStartFinished = nil
        start?.prepareToPlay()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.finishStart() } }
    }

    static func wav(_ wave: Wave) -> Data {
        let rate = 44_100.0
        let count = Int(rate * duration)
        let values = (0..<count).map { wave(Double($0) / rate) }
        let peak = values.map(abs).max() ?? 1
        let samples = values.map { Int16($0 / peak * 0.3 * 32_767) }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))  // PCM, mono
        append(UInt32(rate)); append(UInt32(rate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(count * 2))
        samples.forEach(append)
        return data
    }
}
