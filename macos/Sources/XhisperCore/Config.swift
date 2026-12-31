import Foundation

/// The settings the macOS app reads from xhisperrc, the same file and format
/// as the Linux version. Keys it doesn't use are ignored.
public struct Config: Equatable, Sendable {
    public var parakeetModel = "nemo-parakeet-tdt-0.6b-v2"
    public var corrections = ""
    public var removeFillers = true
    public var silenceThreshold = -50.0
    public var smartInsert = true
    /// The Ollama model that cleans dictations up; empty = none
    public var cleanupModel = ""
    public var cleanupStandardText = true
    public var cleanupTimeout = 10.0
    public var holdToTalk = true
    public var holdSound = true
    /// macOS only: seconds without speech after which a tapped recording
    /// stops by itself; 0 = never
    public var autoStopSeconds = 60.0
    /// macOS only: the key that starts and stops a dictation
    public var macShortcut = "right-option"

    public init() {}

    public init(parsing text: String) {
        self.init()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let (key, value) = Self.parseLine(String(line)) else { continue }
            switch key {
            case "parakeet-model": if !value.isEmpty { parakeetModel = value }
            case "transcription-corrections": corrections = value
            case "remove-fillers": removeFillers = value != "off"
            case "silence-threshold": silenceThreshold = Double(value) ?? silenceThreshold
            case "cleanup-model": cleanupModel = value
            case "post-process-standard": cleanupStandardText = value != "off"
            case "post-process-timeout": cleanupTimeout = Double(value) ?? cleanupTimeout
            case "smart-insert": smartInsert = value != "off"
            case "hold-to-talk": holdToTalk = value != "off"
            case "hold-sound": holdSound = value != "off"
            case "auto-stop-seconds": autoStopSeconds = Double(value) ?? autoStopSeconds
            case "mac-shortcut": if !value.isEmpty { macShortcut = value.lowercased() }
            default: break
            }
        }
    }

    public var isMultilingual: Bool { parakeetModel.hasSuffix("v3") }

    public static var fileURL: URL {
        let env = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? ""
        let base = env.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
            : URL(fileURLWithPath: env)
        return base.appendingPathComponent("xhisper/xhisperrc")
    }

    public static func load() -> Config {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return Config() }
        return Config(parsing: text)
    }

    /// "key : value # note" with xhisper.sh's rules: a "#" inside a quoted
    /// value, or one not preceded by whitespace ("C#"), is kept.
    static func parseLine(_ line: String) -> (String, String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":") else { return nil }
        let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
        var value = String(trimmed[trimmed.index(after: colon)...])
        let quoted = value.trimmingCharacters(in: .whitespaces)
        if quoted.hasPrefix("\""), let close = quoted.dropFirst().lastIndex(of: "\"") {
            return (key, String(quoted[quoted.index(after: quoted.startIndex)..<close]))
        }
        if let comment = value.range(of: #"\s#"#, options: .regularExpression) {
            value = String(value[..<comment.lowerBound])
        }
        return (key, value.trimmingCharacters(in: .whitespaces))
    }
}
