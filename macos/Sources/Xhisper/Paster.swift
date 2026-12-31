import AppKit

/// Inserts text at the cursor by pasting it, then puts the clipboard back.
@MainActor
final class Paster {
    private static let restoreDelay: TimeInterval = 1
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let pasteboard = NSPasteboard.general
    /// What to restore, and the pasteboard state in which to do so
    private var pending: (items: [NSPasteboardItem], changeCount: Int)?

    func paste(_ text: String) {
        // During the last paste's restore delay the clipboard holds that
        // dictation: keep the original saved before it.
        let saved: [NSPasteboardItem]
        if let pending, pending.changeCount == pasteboard.changeCount {
            saved = pending.items
        } else {
            saved = copyItems()
        }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transient)  // clipboard managers skip it
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let changeCount = pasteboard.changeCount
        pending = (saved, changeCount)
        pressCommandV()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay) { [self] in
            guard let pending, pending.changeCount == changeCount else { return }  // a newer paste restores
            self.pending = nil
            guard pasteboard.changeCount == changeCount else { return }  // the user copied something
            pasteboard.clearContents()
            if !pending.items.isEmpty { pasteboard.writeObjects(pending.items) }
        }
    }

    func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Items on a pasteboard can't be written back, only copies of them
    private func copyItems() -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private func pressCommandV() {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)  // V
            event?.flags = .maskCommand
            event?.setIntegerValueField(.eventSourceUserData, value: ShortcutMonitor.ownEventTag)
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
