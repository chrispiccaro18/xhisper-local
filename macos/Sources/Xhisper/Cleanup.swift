import Foundation
import XhisperCore

/// The cleanup model (Spokenly cleanup-1): spoken corrections, repeated
/// words, numbers. See ensure_cleanup_model in xhisper.sh for its prompt
/// format, which the Ollama alias completes.
struct Cleanup {
    private let ollama: Ollama

    /// nil if the settings turn it off
    init?(_ config: Config) {
        guard !config.cleanupModel.isEmpty, config.cleanupStandardText else { return nil }
        ollama = Ollama(model: config.cleanupModel, timeout: config.postProcessTimeout)
    }

    func preload() { ollama.preload() }

    /// The cleaned text, or the original if anything goes wrong
    func run(_ text: String) async -> String {
        guard text.count <= maxCleanupLength else {
            Log.write("cleanup skipped: the text is too long")
            return text
        }
        let start = Date()
        do {
            let cleaned = try await ollama.generate("text: \(text)")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard isPlausibleCleanup(cleaned, of: text) else { throw Ollama.Failure(description: "implausible result") }
            Log.write(String(format: "cleanup took %.2fs, ", Date().timeIntervalSince(start))
                + (cleaned == text ? "no changes" : "\(text.count) to \(cleaned.count) characters"))
            return cleaned
        } catch {
            Log.write("cleanup failed, using the text as is: \(Ollama.describe(error))")
            return text
        }
    }
}
