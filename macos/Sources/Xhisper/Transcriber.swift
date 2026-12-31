import FluidAudio
import Foundation
import XhisperCore

/// Parakeet on the Neural Engine, kept loaded between dictations.
/// The models download once, to ~/Library/Application Support/FluidAudio.
actor Transcriber {
    private struct Models {
        let asr: AsrManager
        /// nil if it couldn't be loaded: dictation works without it
        let vad: VadManager?
    }

    /// Silero's probability that a recording has any speech, below which
    /// Parakeet isn't run: it makes up "Uh" or "Okay." from a click.
    private static let speechThreshold: Float = 0.5

    private let version: AsrModelVersion
    private let onProgress: @Sendable (Double?) -> Void
    private var loading: Task<Models, Error>?

    /// `onProgress` gets the fraction loaded, nil when done or failed.
    init(multilingual: Bool, onProgress: @escaping @Sendable (Double?) -> Void = { _ in }) {
        version = multilingual ? .v3 : .v2
        self.onProgress = onProgress
    }

    func warmUp() async throws { _ = try await models() }

    /// Empty if there was no speech
    func transcribe(_ samples: [Float]) async throws -> String {
        let models = try await models()
        if let vad = models.vad, let results = try? await vad.process(samples),
            !results.contains(where: { $0.probability >= Self.speechThreshold }) {
            return ""
        }
        return try await Self.run(models.asr, samples)
    }

    /// Which of the samples' VAD chunks have speech; nil if that's unknown
    func speech(in samples: [Float]) async -> [Bool]? {
        guard let vad = try? await models().vad, let results = try? await vad.process(samples) else { return nil }
        return results.map { $0.probability >= Self.speechThreshold }
    }

    private func models() async throws -> Models {
        if loading == nil { loading = Task { [version, onProgress] in try await Self.load(version, onProgress) } }
        do {
            return try await loading!.value
        } catch {
            loading = nil  // the next dictation tries again
            throw error
        }
    }

    private static func load(_ version: AsrModelVersion, _ onProgress: @escaping @Sendable (Double?) -> Void)
        async throws -> Models
    {
        let start = Date()
        defer { onProgress(nil) }
        onProgress(0)
        let loaded = try await AsrModels.downloadAndLoad(version: version) { onProgress($0.fractionCompleted) }
        let asr = AsrManager()
        try await asr.loadModels(loaded)
        var vad: VadManager?
        do { vad = try await VadManager() } catch { Log.write("speech detection unavailable: \(error)") }
        _ = try? await run(asr, [Float](repeating: 0, count: 16_000))  // the first run is slower
        Log.write(String(format: "models loaded in %.1fs", Date().timeIntervalSince(start)))
        return Models(asr: asr, vad: vad)
    }

    private static func run(_ asr: AsrManager, _ samples: [Float]) async throws -> String {
        // Parakeet refuses less than 0.3s
        let padded = samples + [Float](repeating: 0, count: max(0, 8_000 - samples.count))
        var state = TdtDecoderState.make()
        return try await asr.transcribe(padded, decoderState: &state).text
    }
}

struct Dictation: Sendable {
    let text: String
    /// Before the cleanup model
    let original: String
}

/// What a recording says: transcribed, without fillers, corrected, cleaned
/// up. nil if it's silent or has no speech.
func dictatedText(_ samples: [Float], transcriber: Transcriber, config: Config) async throws -> Dictation? {
    let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
    guard Double(peak) >= pow(10, config.silenceThreshold / 20) else { return nil }
    var text = try await transcriber.transcribe(samples)
    // Fillers are English: "er" and "um" are ordinary words in German
    if config.removeFillers, !config.isMultilingual { text = dropFillers(text) }
    text = applyCorrections(text, rules: config.corrections).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    return Dictation(text: await Cleanup(config)?.run(text) ?? text, original: text)
}
