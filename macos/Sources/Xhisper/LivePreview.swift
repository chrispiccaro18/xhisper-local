import Foundation
import XhisperCore

/// The words heard so far in a recording. Each pass transcribes only the last
/// seconds, a single model window, so it costs the same however long the
/// recording is. The final text is transcribed separately, from all of it.
struct LivePreview {
    static let interval: Duration = .milliseconds(700)
    /// Below Parakeet's 15s window
    static let window = Int(14 * Recorder.sampleRate)

    private let transcriber: Transcriber
    private let config: Config
    private var heard = 0

    init(transcriber: Transcriber, config: Config) {
        self.transcriber = transcriber
        self.config = config
    }

    /// `latest`: the recording's last `window` samples at most, of `total`.
    /// nil if there's nothing new to show.
    mutating func update(_ latest: [Float], total: Int) async -> String? {
        // At least half a second, for the speech detector
        let new = latest.suffix(max(total - heard, 8_000))
        heard = total
        guard let speech = await transcriber.speech(in: Array(new)), speech.contains(true),
            var text = await transcriber.preview(latest)
        else { return nil }
        text = tidy(text, config: config)
        return text.isEmpty ? nil : previewText(text, cut: total > latest.count)
    }
}
