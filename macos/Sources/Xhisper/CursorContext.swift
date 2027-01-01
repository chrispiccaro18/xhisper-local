import AppKit
import ApplicationServices

/// The text before and after the cursor (or the selection, which a paste
/// replaces), as the focused field reports it through Accessibility.
struct CursorContext: Sendable {
    let before: String
    let after: String

    private static let reach = 200
    /// An app that hangs must not hold the dictation up
    private static let timeout: Float = 0.2

    /// Terminals report their whole screen, where a program's prompt, borders
    /// and hints look like text around the cursor.
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.superlogical.rex", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "dev.warp.Warp-Stable",
    ]

    static func isTerminal(_ app: NSRunningApplication) -> Bool {
        terminals.contains(app.bundleIdentifier ?? "")
    }

    /// Electron apps such as Slack report no text until asked to. Called when
    /// a recording starts, as they need a moment.
    static func prepare(_ app: NSRunningApplication) {
        guard let bundle = app.bundleURL, FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        DispatchQueue.global(qos: .userInitiated).async {
            AXUIElementSetMessagingTimeout(element, timeout)
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    /// The context, or nil and why there is none (for the log)
    static func read(from pid: pid_t) async -> (CursorContext?, String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: readNow(pid)) }
        }
    }

    /// Whether the focused field is a single line, such as a subject or a
    /// search field
    static func isSingleLine(in pid: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, timeout)
                var role: String?
                if let field = attribute(app, kAXFocusedUIElementAttribute), CFGetTypeID(field) == AXUIElementGetTypeID() {
                    role = attribute(field as! AXUIElement, kAXRoleAttribute) as? String
                }
                continuation.resume(returning: role == kAXTextFieldRole || role == kAXComboBoxRole)
            }
        }
    }

    private static func readNow(_ pid: pid_t) -> (CursorContext?, String) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute),
            CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return (nil, "no focused field") }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, timeout)
        let role = attribute(field, kAXRoleAttribute) as? String ?? "?"
        if attribute(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            return (nil, "password field")
        }
        guard let value = attribute(field, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID()
        else { return (nil, "\(role) reports no cursor") }
        var selection = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &selection), selection.location >= 0, selection.length >= 0
        else { return (nil, "\(role) reports no cursor") }

        let text = attribute(field, kAXValueAttribute) as? String
        let length = (attribute(field, kAXNumberOfCharactersAttribute) as? Int) ?? text?.utf16.count ?? 0
        // Some empty fields report their placeholder as text
        if let text, !text.isEmpty, text == attribute(field, kAXPlaceholderValueAttribute) as? String {
            return (CursorContext(before: "", after: ""), "\(role), empty")
        }
        let end = selection.location + selection.length
        guard end <= length else { return (nil, "\(role) reports a cursor past its text") }
        func string(_ location: Int, _ count: Int) -> String? {
            guard count > 0 else { return "" }
            var range = CFRange(location: location, length: count)
            var result: CFTypeRef?
            if let parameter = AXValueCreate(.cfRange, &range),
                AXUIElementCopyParameterizedAttributeValue(
                    field, kAXStringForRangeParameterizedAttribute as CFString, parameter, &result) == .success,
                let string = result as? String {
                return string
            }
            guard let text = text as NSString?, location + count <= text.length else { return nil }
            return text.substring(with: NSRange(location: location, length: count))
        }
        let start = max(0, selection.location - reach)
        guard let before = string(start, selection.location - start),
            let after = string(end, min(reach, length - end))
        else { return (nil, "\(role) reports no text") }
        // Editors pad empty lines with invisible characters
        func clean(_ string: String) -> String {
            string.filter { !"\u{FEFF}\u{200B}\u{FFFC}".contains($0) }
        }
        return (CursorContext(before: clean(before), after: clean(after)),
            "\(role), \(before.count) before, \(after.count) after")
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
