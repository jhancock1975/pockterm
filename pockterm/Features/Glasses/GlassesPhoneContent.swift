import SwiftUI

/// The phone's content area in glasses mode: a trackpad for the pointer on the
/// glasses, or the active session's files, where the terminal would be; and the
/// keyboard typing into the terminal on the glasses. While the session isn't
/// connected, it shows the session's status instead, with its buttons live.
///
/// Keyboard avoidance is manual, the same way AssistantView does it: iOS 26's
/// automatic avoidance uses a keyboard frame that leaves out the predictive
/// bar. SessionTabsView's root already ignores the keyboard safe area.
struct GlassesPhoneContent: View {
    let session: TerminalSession
    let manager: SessionManager
    /// Bumped by the top bar's Show Keyboard button.
    let focusRequest: Int
    @Binding var keyboardUp: Bool

    /// Bumped here when a file-browser text box closes.
    @State private var textEntryRefocus = 0
    @State private var containerBottom: CGFloat = 0
    @State private var keyboardTop: CGFloat = .infinity
    @AppStorage("glassesPhonePane") private var pane = GlassesPhonePane.trackpad
    @AppStorage(GlassesMouseInput.enabledKey) private var mouseOn = false
    private let mouse = GlassesMouseInput.shared.status

    private var keyboardOverlap: CGFloat { max(0, containerBottom - keyboardTop) }

    var body: some View {
        ZStack {
            KeyboardProxyHost(terminalView: session.terminalView,
                              focusRequest: focusRequest &+ textEntryRefocus,
                              onFocusChange: { keyboardUp = $0 })
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if session.status == .connected {
                VStack(spacing: 0) {
                    Picker("Phone Screen", selection: $pane) {
                        Text("Trackpad").tag(GlassesPhonePane.trackpad)
                        Text("Files").tag(GlassesPhonePane.files)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("glasses-phone-pane")
                    switch pane {
                    case .trackpad:
                        if mouse.connected && !mouseOn { MouseOffBanner() }
                        GlassesTrackpadView()
                    case .files:
                        FilesBrowserView(model: session.files, embedded: true,
                                         onTextEntryEnded: { textEntryRefocus &+= 1 })
                            .id(session.id)
                    }
                }
                .environment(\.colorScheme, .dark)
                .padding(.bottom, keyboardOverlap)
                .animation(.easeOut(duration: 0.2), value: keyboardOverlap)
            } else {
                SessionStatusView(session: session, manager: manager)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if DEBUG
        // UI tests can't see the glasses: whether their keyboard is up.
        .overlay(alignment: .bottomTrailing) {
            Text(verbatim: GlassesScreenKeyboard.shared.isUp ? "kb up" : "kb down")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
                .accessibilityIdentifier("glasses-screen-kb-state")
                .allowsHitTesting(false)
        }
        #endif
        .background(keyboardOverlapReader)
        .background(MouseModePresenter(isOn: mouseOn && session.status == .connected,
                                       terminal: session.terminalView)
            .frame(width: 0, height: 0))
    }

    private var keyboardOverlapReader: some View {
        GeometryReader { geo in
            let bottom = geo.frame(in: .global).maxY
            Color.clear
                .onAppear { containerBottom = bottom }
                .onChange(of: bottom) { containerBottom = bottom }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                    guard let top = KeyboardGeometry.top(from: note) else { return }
                    keyboardTop = top
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillHideNotification)) { _ in
                    keyboardTop = .infinity
                }
        }
    }
}

/// What the phone shows in glasses mode while the session is connected.
enum GlassesPhonePane: String {
    case trackpad, files
}
