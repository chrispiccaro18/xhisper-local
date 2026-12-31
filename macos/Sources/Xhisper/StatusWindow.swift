import AppKit
import SwiftUI

/// The small floating status near the bottom of the screen. It never takes
/// the focus or clicks.
@MainActor
final class StatusWindow {
    private struct Content: View {
        let text: String
        let recording: Bool

        var body: some View {
            HStack(spacing: 8) {
                if recording { Circle().fill(.red).frame(width: 9, height: 9) }
                Text(text).font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
        }
    }

    private let panel: NSPanel
    private var generation = 0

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

    func hide() {
        generation += 1
        panel.orderOut(nil)
    }

    private func present(_ text: String, _ recording: Bool, _ duration: TimeInterval?) {
        let view = NSHostingView(rootView: Content(text: text, recording: recording))
        let size = view.fittingSize
        panel.contentView = view
        // The screen with the focused window
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrame(
                NSRect(x: area.midX - size.width / 2, y: area.minY + 60, width: size.width, height: size.height),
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
