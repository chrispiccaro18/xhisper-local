import Foundation
import XhisperCore

/// The cleanup model (Spokenly cleanup-1), run by Ollama on this Mac: spoken
/// corrections, repeated words, numbers. See ensure_cleanup_model in
/// xhisper.sh for its prompt format, which the Ollama alias completes.
struct Cleanup {
    let model: String
    let timeout: TimeInterval

    private struct Response: Decodable {
        let response: String
        let done_reason: String?
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// nil if the settings turn it off
    init?(_ config: Config) {
        guard !config.cleanupModel.isEmpty, config.cleanupStandardText else { return nil }
        model = config.cleanupModel
        timeout = config.cleanupTimeout
    }

    /// Loads the model, which Ollama unloads after 5 idle minutes, while the
    /// user speaks
    func preload() {
        Task { _ = try? await request(["model": model]) }
    }

    /// The cleaned text, or the original if anything goes wrong
    func run(_ text: String) async -> String {
        guard text.count <= maxCleanupLength else {
            Log.write("cleanup skipped: the text is too long")
            return text
        }
        let start = Date()
        do {
            let data = try await request(["model": model, "prompt": "text: \(text)", "stream": false])
            let result = try JSONDecoder().decode(Response.self, from: data)
            let cleaned = result.response.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard result.done_reason != "length", isPlausibleCleanup(cleaned, of: text) else {
                throw Failure(description: "implausible result")
            }
            Log.write(String(format: "cleanup took %.2fs, ", Date().timeIntervalSince(start))
                + (cleaned == text ? "no changes" : "\(text.count) to \(cleaned.count) characters"))
            return cleaned
        } catch {
            Log.write("cleanup failed, using the text as is: \((error as? URLError)?.localizedDescription ?? "\(error)")")
            return text
        }
    }

    private func request(_ body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/generate")!, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(description: status == 404 ? "Ollama has no model \(model)" : "Ollama answered \(status)")
        }
        return data
    }
}
