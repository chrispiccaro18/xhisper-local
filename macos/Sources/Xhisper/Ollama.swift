import Foundation

/// A model run by Ollama on this Mac
struct Ollama {
    let model: String
    let timeout: TimeInterval
    /// Sent with every request: Ollama reloads a model if they change
    var options: [String: Any] = [:]

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private struct Response: Decodable {
        let response: String
        let done_reason: String?
    }

    /// Loads the model, which Ollama unloads after 5 idle minutes, while the
    /// user speaks
    func preload() {
        Task { _ = try? await request([:]) }
    }

    func generate(_ prompt: String, system: String? = nil) async throws -> String {
        var body: [String: Any] = ["prompt": prompt, "stream": false]
        if let system {
            body["system"] = system
            body["think"] = false
        }
        let result = try JSONDecoder().decode(Response.self, from: await request(body))
        guard result.done_reason != "length" else { throw Failure(description: "the result was cut off") }
        return result.response
    }

    private func request(_ fields: [String: Any]) async throws -> Data {
        var body = fields
        body["model"] = model
        if !options.isEmpty { body["options"] = options }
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

    static func describe(_ error: Error) -> String { (error as? URLError)?.localizedDescription ?? "\(error)" }
}
