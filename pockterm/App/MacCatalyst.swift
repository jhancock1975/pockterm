import SwiftUI

#if targetEnvironment(macCatalyst)
import UIKit

/// Menu bar commands for the Mac build. Copy and Paste come from the system
/// Edit menu and reach the terminal through the responder chain.
struct MacCommands: Commands {
    let sessions: SessionManager

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Session") { sessions.minimize() }
                .keyboardShortcut("t", modifiers: .command)
            Button("Close Session") {
                if let active = sessions.active { sessions.close(active) }
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
            .disabled(sessions.active == nil)
        }
        CommandMenu("Session") {
            Button("Next Session") { step(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(sessions.sessions.count < 2)
            Button("Previous Session") { step(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(sessions.sessions.count < 2)
        }
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { sessions.active?.zoom(by: 1) }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(sessions.active == nil)
            Button("Zoom Out") { sessions.active?.zoom(by: -1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(sessions.active == nil)
            Button("Actual Size") { sessions.active?.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(sessions.active == nil)
        }
    }

    private func step(_ offset: Int) {
        let all = sessions.sessions
        guard let index = all.firstIndex(where: { $0.id == sessions.activeID }), !all.isEmpty else { return }
        sessions.focus(all[(index + offset + all.count) % all.count])
    }
}

/// Gives the Mac window a usable default and minimum size. A terminal in the
/// phone-sized window Catalyst starts with is cramped.
struct MacWindowSizer: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Probe: UIView {
        private var done = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard !done, let scene = window?.windowScene else { return }
            done = true
            scene.sizeRestrictions?.minimumSize = CGSize(width: 640, height: 420)
            let current = window?.bounds.size ?? .zero
            if current.width < 900 || current.height < 600 {
                scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 0, y: 0, width: 1000, height: 680)))
            }
        }
    }
}
#endif
