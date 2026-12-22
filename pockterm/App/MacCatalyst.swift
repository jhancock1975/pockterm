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
            // The system lays the window out after this runs, so wait for it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak scene] in
                guard let scene else { return }
                scene.sizeRestrictions?.minimumSize = CGSize(width: 640, height: 420)
                #if DEBUG
                if DemoData.isOn { // 16:10, the shape the Mac App Store asks for
                    scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 120, y: 80, width: 1280, height: 800)))
                    return
                }
                #endif
                let size = (scene.windows.first?.bounds.size ?? .zero)
                if size.width < 900 || size.height < 600 {
                    scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 0, y: 0, width: 1000, height: 680))) { error in
                        NSLog("MacWindowSizer: geometry update refused: \(error)")
                    }
                }
            }
        }
    }
}
/// Hides the window's title while this view is on screen. The terminal covers
/// the whole window, but the title bar would go on naming the screen under it.
struct MacWindowTitleHider: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Probe: UIView {
        private weak var titlebar: UITitlebar?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let bar = window?.windowScene?.titlebar {
                titlebar = bar
                bar.titleVisibility = .hidden
            } else {
                titlebar?.titleVisibility = .visible
            }
        }
    }
}
#endif

extension View {
    /// Hosts, usernames, ports, key labels: text a computer reads. The Mac's
    /// autocorrect popover swallows the next click and capitalizes the first
    /// letter, and neither helps here.
    func technicalField() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    /// The terminal names its host in its own tab, so on the Mac the window
    /// title goes while it is up.
    @ViewBuilder func macHidesWindowTitle() -> some View {
        #if targetEnvironment(macCatalyst)
        background { MacWindowTitleHider().accessibilityHidden(true) }
        #else
        self
        #endif
    }

    /// Mac list rows hug their content; tall ones need air above and below.
    @ViewBuilder func macRowPadding() -> some View {
        #if targetEnvironment(macCatalyst)
        padding(.vertical, 6)
        #else
        self
        #endif
    }

    /// Catalyst sizes a sheet to its content, which for a form is a narrow
    /// strip. Give editors room on the Mac; other platforms are untouched.
    @ViewBuilder func macSheetSize() -> some View {
        #if targetEnvironment(macCatalyst)
        frame(minWidth: 520, idealWidth: 560, minHeight: 640, idealHeight: 700)
        #else
        self
        #endif
    }
}
