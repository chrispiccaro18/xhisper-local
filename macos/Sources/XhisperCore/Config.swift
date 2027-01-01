import Foundation

/// The settings the macOS app reads from xhisperrc, the same file and format
/// as the Linux version. Keys it doesn't use are ignored.
public struct Config: Equatable, Sendable {
    public var parakeetModel = "nemo-parakeet-tdt-0.6b-v2"
    public var corrections = ""
    public var removeFillers = true
    public var silenceThreshold = -50.0
    public var smartInsert = true
    /// Show the words heard so far while recording
    public var livePreview = true
    public var muteWhileDictating = false
    /// macOS only: the status at the top of the screen, else at the bottom
    public var statusAtTop = true
    /// The Ollama model that cleans dictations up; empty = none
    public var cleanupModel = ""
    public var cleanupStandardText = true
    /// The Ollama instruct model for email mode; empty = none
    public var postProcessModel = ""
    /// auto (email mode in mail apps), email (everywhere) or standard (never)
    public var postProcessMode = "auto"
    public var postProcessTimeout = 10.0
    public var holdToTalk = true
    /// macOS only: which sounds play when a recording starts and stops, or
    /// "off"
    public var sounds = "marimba"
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
            case "post-process-timeout": postProcessTimeout = Double(value) ?? postProcessTimeout
            case "post-process-model": postProcessModel = value
            case "post-process-mode": if !value.isEmpty { postProcessMode = value.lowercased() }
            case "streaming-preedit": livePreview = value != "off"
            // macOS has no supported way to tell what's playing, so to pause
            // could start something: pause mutes too
            case "media-while-dictating": muteWhileDictating = ["mute", "pause"].contains(value)
            case "status-position": statusAtTop = value != "bottom"
            case "smart-insert": smartInsert = value != "off"
            case "hold-to-talk": holdToTalk = value != "off"
            case "start-stop-sounds": if !value.isEmpty { sounds = value.lowercased() }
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

    /// The settings file's text with one setting changed, or added at the end
    public static func setting(_ key: String, to value: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        // The last one counts, as when parsing
        if let index = lines.lastIndex(where: { parseLine($0)?.0 == key }) {
            lines[index] = "\(key) : \(value)"
            return lines.joined(separator: "\n")
        }
        return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "\(key) : \(value)\n"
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
