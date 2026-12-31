import AppKit
import SwiftUI

/// The small floating status at the top or bottom center of the screen. It never takes
/// the focus or clicks.
@MainActor
final class StatusWindow {
    private struct Content: View {
        let text: String
        let recording: Bool
        /// Dictated words: a fixed width, so it doesn't jump as they change
        let preview: Bool

        var body: some View {
            HStack(spacing: 8) {
                if recording { Circle().fill(.red).frame(width: 9, height: 9) }
                if preview {
                    Text(text).font(.system(size: 13)).lineLimit(1).truncationMode(.head)
                        .frame(width: 540, alignment: .leading)
                } else {
                    Text(text).font(.system(size: 13, weight: .medium))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
        }
    }

    private let panel: NSPanel
    private var generation = 0
    var atTop = true

    init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// `after`: don't show it if replaced or hidden sooner
    func show(_ text: String, recording: Bool = false, after delay: TimeInterval = 0, for duration: TimeInterval? = nil) {
        generation += 1
        let current = generation
        guard delay > 0 else { return present(text, recording, duration) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            if generation == current { present(text, recording, duration) }
        }
    }

    func showPreview(_ text: String) {
        generation += 1
        present(text, true, nil, preview: true)
    }

    func hide() {
        generation += 1
        panel.orderOut(nil)
    }

    private func present(_ text: String, _ recording: Bool, _ duration: TimeInterval?, preview: Bool = false) {
        let view = NSHostingView(rootView: Content(text: text, recording: recording, preview: preview))
        let size = view.fittingSize
        panel.contentView = view
        // The screen with the focused window
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            // The visible frame is below the menu bar, and so the notch
            let y = atTop ? area.maxY - size.height - 12 : area.minY + 60
            panel.setFrame(
                NSRect(x: area.midX - size.width / 2, y: y, width: size.width, height: size.height),
                display: true)
        }
        panel.orderFrontRegardless()
        guard let duration else { return }
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [self] in
            if generation == current { hide() }
        }
    }
}
