import AVFoundation

/// One recording from the default microphone, as 16kHz mono samples.
/// Make a new one per dictation. The engine is driven on a private queue, as
/// starting it can take a few hundred milliseconds.
final class Recorder: @unchecked Sendable {
    static let sampleRate = 16_000.0

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private let queue = DispatchQueue(label: "xhisper.recorder", qos: .userInteractive)
    private var engine: AVAudioEngine?  // on queue
    private var observer: NSObjectProtocol?  // on queue
    private var ended = false  // on queue

    private let lock = NSLock()
    private var samples: [Float] = []  // under lock
    private var converter: AVAudioConverter?  // under lock
    private var firstAudio: TimeInterval?  // under lock
    private var cutoff: TimeInterval = 0  // under lock
    private let output = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate, channels: 1, interleaved: false)!

    func start(onFailure: @escaping @MainActor (Error) -> Void) {
        queue.async { [self] in
            guard !ended else { return }
            do {
                try startEngine(onFailure: onFailure)
            } catch {
                stopEngine()
                DispatchQueue.main.async { MainActor.assumeIsolated { onFailure(error) } }
            }
        }
    }

    /// What has been recorded so far, from a position on
    func samples(from start: Int) -> [Float] {
        lock.withLock { Array(samples.dropFirst(start)) }
    }

    /// When the first sample was recorded, as system uptime
    var audioStart: TimeInterval? { lock.withLock { firstAudio } }

    /// Leaves out what is recorded before a time (system uptime). For the
    /// first moments only: it moves the samples' positions.
    func discardAudio(before time: TimeInterval) {
        lock.withLock {
            cutoff = time
            if let firstAudio, time > firstAudio {
                samples.removeFirst(min(samples.count, Int((time - firstAudio) * Self.sampleRate)))
            }
        }
    }

    /// The last `count` samples at most, and how many there are in all
    func latest(_ count: Int) -> (samples: [Float], total: Int) {
        lock.withLock { (Array(samples.suffix(count)), samples.count) }
    }

    func stop() async -> [Float] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                ended = true
                stopEngine()
                continuation.resume(returning: lock.withLock { samples })
            }
        }
    }

    private func startEngine(onFailure: @escaping @MainActor (Error) -> Void) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw Failure(errorDescription: "No microphone found")
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        // The engine stops when the input device changes: a headset that
        // connects, or a Bluetooth one switching to its microphone. Go on
        // with the new device, keeping what was recorded.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            queue.async { [weak self] in
                guard let self, !ended, self.engine === engine, !engine.isRunning else { return }
                Log.write("audio device changed: restarting the recorder")
                stopEngine()
                start(onFailure: onFailure)
            }
        }
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let mono = Self.mixDown(buffer) else { return }
        let end = ProcessInfo.processInfo.systemUptime
        let start = end - Double(buffer.frameLength) / buffer.format.sampleRate
        lock.withLock {
            if firstAudio == nil { firstAudio = start }
            if converter?.inputFormat != mono.format {
                converter = AVAudioConverter(from: mono.format, to: output)
            }
            let capacity = AVAudioFrameCount(
                Double(mono.frameLength) * output.sampleRate / mono.format.sampleRate) + 64
            guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
                return
            }
            var supplied = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                status.pointee = supplied ? .noDataNow : .haveData
                defer { supplied = true }
                return supplied ? nil : mono
            }
            guard error == nil, let data = converted.floatChannelData else { return }
            let recorded = UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength))
            samples.append(contentsOf: recorded.dropFirst(max(0, Int((cutoff - start) * Self.sampleRate))))
        }
    }

    private static func mixDown(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let channels = Int(buffer.format.channelCount)
        guard channels > 1 else { return buffer }
        guard let input = buffer.floatChannelData,
            let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
            let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
            let out = mono.floatChannelData?[0]
        else { return nil }
        mono.frameLength = buffer.frameLength
        let stride = buffer.stride
        for frame in 0..<Int(buffer.frameLength) {
            var sum: Float = 0
            for channel in 0..<channels { sum += input[channel][frame * stride] }
            out[frame] = sum / Float(channels)
        }
        return mono
    }
}
