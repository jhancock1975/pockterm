import SwiftUI
import SwiftTerm
import GameController

/// Everything the glasses show: the active session's terminal, full screen
/// and nothing else, or an idle screen when there's no terminal to show.
struct GlassesRootView: View {
    let manager: SessionManager
    let display: ExternalDisplay
    let sceneID: ObjectIdentifier
    private let screenKeyboard = GlassesScreenKeyboard.shared

    var body: some View {
        ZStack {
            Color.black
            switch content {
            case .terminal(let id):
                if let session = manager.sessions.first(where: { $0.id == id }) {
                    // The terminal gives up the bottom of the glasses to the
                    // keyboard drawn there, rather than sitting under it.
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            ZStack {
                                TerminalHostView(terminalView: session.terminalView, avoidsKeyboard: false)
                                // Display-only here: its buttons are live on the phone.
                                SessionStatusView(session: session, manager: manager)
                                    .environment(\.dynamicTypeSize, .accessibility2)
                                    .allowsHitTesting(false)
                                GlassesKeyboardButton()
                            }
                            if screenKeyboard.isUp {
                                GlassesKeyboardView(model: screenKeyboard)
                                    .frame(height: geo.size.height * GlassesKeyboardLayout.heightFraction)
                            }
                        }
                    }
                }
            case .idle:
                GlassesIdleView()
            }
        }
        .ignoresSafeArea()
        // A connected mouse drives a pointer on the glasses (#67).
        .onAppear {
            GlassesMouseInput.shared.start()
            GlassesPointer.shared.onHotspot = {
                NotificationCenter.default.post(name: .glassesToggleKeyboard, object: nil)
            }
            GlassesPointer.shared.onSecondaryHotspot = {
                let k = GlassesScreenKeyboard.shared
                if k.isUp { k.isUp = false } else { k.switchToGlasses() }
            }
        }
        .onChange(of: pointerTarget.map(ObjectIdentifier.init), initial: true) {
            GlassesPointer.shared.target = pointerTarget
        }
        .onDisappear {
            if GlassesPointer.shared.target === pointerTarget { GlassesPointer.shared.target = nil }
        }
    }

    /// The terminal the glasses show, if any: the one the mouse acts on.
    private var pointerTarget: TerminalView? {
        guard case .terminal(let id) = content else { return nil }
        return manager.sessions.first(where: { $0.id == id })?.terminalView
    }

    private var content: GlassesContent {
        GlassesContent.resolve(isPrimary: display.isPrimary(sceneID),
                               activeID: manager.activeID,
                               sessionIDs: manager.sessions.map(\.id),
                               isMinimized: manager.isMinimized)
    }
}

extension Notification.Name {
    /// The glasses' Keyboard button was clicked: the phone shows or hides its
    /// keyboard and key bar.
    static let glassesToggleKeyboard = Notification.Name("pockterm.glassesToggleKeyboard")
}

/// A small control in the glasses' bottom-right corner, clicked with the
/// glasses pointer (trackpad or mouse): it brings up the phone's keyboard
/// with the key bar (ctrl, esc, arrows...), or takes it away. It's drawn here
/// and never touched; `GlassesPointer` runs it when a click lands on it.
/// Dimmer while a hardware keyboard is attached, but always there.
private struct GlassesKeyboardButton: View {
    @State private var hardwareKeyboard = GlassesScreenKeyboard.hardwareKeyboardAttached
    @State private var screenFrame: CGRect?
    private let screenKeyboard = GlassesScreenKeyboard.shared

    /// The Screen Keyboard button, for the trackpad: there the Keyboard
    /// button brings up the phone's keyboard. In Mouse Mode the Keyboard
    /// button is the screen keyboard's, unless a hardware keyboard is there.
    private var showsScreenButton: Bool { !screenKeyboard.mouseModeUp || hardwareKeyboard }

    private func placeScreenHotspot() {
        guard showsScreenButton, let f = screenFrame else { GlassesPointer.shared.secondaryHotspot = nil; return }
        // Out to the screen's bottom-left corner, as the Keyboard button's reaches the right.
        GlassesPointer.shared.secondaryHotspot = CGRect(
            x: f.minX - 200, y: f.minY - 8, width: f.width + 8 + 200, height: f.height + 8 + 200)
    }

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Label("Keyboard", systemImage: "keyboard")
                    .font(.system(size: 22, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.6), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.5), lineWidth: 1))
                    .foregroundStyle(.white)
                    .opacity(hardwareKeyboard ? 0.4 : 0.85)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        // Out to the screen's corner too, which a pointer pressed
                        // into the corner reaches; the edges can't be overshot.
                        GlassesPointer.shared.hotspot = CGRect(
                            x: $0.minX - 8, y: $0.minY - 8, width: $0.width + 8 + 200, height: $0.height + 8 + 200)
                    }
                    .accessibilityIdentifier("glasses-keyboard-button")
            }
        }
        .overlay(alignment: .bottomLeading) {
            Label("Screen Keyboard", systemImage: "keyboard.badge.ellipsis")
                .font(.system(size: 22, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.6), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.5), lineWidth: 1))
                .foregroundStyle(.white)
                .opacity(showsScreenButton ? 0.85 : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screenFrame = $0; placeScreenHotspot() }
                .onChange(of: showsScreenButton) { placeScreenHotspot() }
                .accessibilityIdentifier("glasses-screen-keyboard-button")
        }
        .padding(16)
        .allowsHitTesting(false)
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            hardwareKeyboard = GlassesScreenKeyboard.hardwareKeyboardAttached
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            hardwareKeyboard = GlassesScreenKeyboard.hardwareKeyboardAttached
        }
    }
}

/// The Pockterm mark (the same `>_` tile as pockterm.com) and one line saying
/// where to go next.
private struct GlassesIdleView: View {
    private static let tile = Color(red: 0.04, green: 0.07, blue: 0.13)
    private static let green = Color(red: 0.25, green: 0.82, blue: 0.50)

    var body: some View {
        VStack(spacing: 32) {
            RoundedRectangle(cornerRadius: 36)
                .fill(Self.tile)
                .frame(width: 160, height: 160)
                .overlay(Text(verbatim: ">_")
                    .font(.system(size: 76, weight: .bold, design: .monospaced))
                    .foregroundStyle(Self.green))
            Text("Open a session on your phone")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}
