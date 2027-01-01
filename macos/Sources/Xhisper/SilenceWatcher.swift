import FluidAudio
import Foundation
import XhisperCore

/// Follows a recording and tells when it has gone too long without speech
struct SilenceWatcher {
    /// Enough audio for the speech detector to settle in
    static let batch = VadManager.chunkSize * 16  // 4.1s

    private let transcriber: Transcriber
    private var timer: SilenceTimer
    private(set) var position = 0

    init(transcriber: Transcriber, limit: TimeInterval) {
        self.transcriber = transcriber
        timer = SilenceTimer(limit: limit)
    }

    /// `samples`: the recording from `position` on. Uses them a full batch at
    /// a time. nil if there's no speech detector.
    mutating func hasExpired(_ samples: [Float]) async -> Bool? {
        var start = 0
        while samples.count - start >= Self.batch {
            let batch = Array(samples[start..<start + Self.batch])
            guard let speech = await transcriber.speech(in: batch) else { return nil }
            timer.add(speech, seconds: Double(VadManager.chunkSize) / Recorder.sampleRate)
            start += Self.batch
            position += Self.batch
            if timer.expired { return true }
        }
        return false
    }
}
