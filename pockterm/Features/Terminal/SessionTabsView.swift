import SwiftUI
import SwiftData
import SwiftTerm

/// Hosts an existing `TerminalView` (owned by a session) inside SwiftUI.
/// Keyboard avoidance is done in UIKit via `keyboardLayoutGuide`, which stays
/// correct across rotations where SwiftUI's automatic avoidance leaves the
/// terminal's bottom rows behind the accessory bar.
///
/// A view lives in one window at a time, and the same terminal moves between
/// the phone and the glasses. So every update makes sure this container holds
/// exactly the terminal it was given. That covers plugging in, unplugging and
/// switching sessions, without either side knowing about the other.
///
/// Updates alone aren't enough when the glasses come straight back, as they
/// do when the app returns from the background: the phone's container can
/// take the terminal back in its last update and then be removed, leaving the
/// terminal in no window and the glasses black. So a container leaving its
/// window hands its terminal to another one still on screen, and one arriving
/// in a window takes its terminal if it has nowhere else to be.
struct TerminalHostView: UIViewRepresentable {
    let terminalView: TerminalView
    /// Off on the glasses, where there's no keyboard to make room for.
    var avoidsKeyboard = true

    func makeUIView(context: Context) -> TerminalHostContainer {
        let container = TerminalHostContainer()
        container.avoidsKeyboard = avoidsKeyboard
        container.adopt(terminalView)
        return container
    }

    func updateUIView(_ container: TerminalHostContainer, context: Context) {
        container.avoidsKeyboard = avoidsKeyboard
        if terminalView.superview !== container { container.adopt(terminalView) }
        // Subviews SwiftTerm adds after makeUIView (its own scroller and
        // accessory views) would otherwise inherit the mirrored default.
        container.pinLeftToRightForTerminalContent()
    }
}

final class TerminalHostContainer: UIView {
    var avoidsKeyboard = true
    /// The terminal this container is meant to show.
    private(set) weak var terminal: TerminalView?
    #if targetEnvironment(macCatalyst)
    private var background: NSKeyValueObservation?
    #endif

    /// Every live container, so a terminal losing its window can find another.
    private static let all = NSHashTable<TerminalHostContainer>.weakObjects()

    override init(frame: CGRect) {
        super.init(frame: frame)
        Self.all.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func adopt(_ terminalView: TerminalView) {
        terminal = terminalView
        for case let stale as TerminalView in subviews where stale !== terminalView {
            stale.removeFromSuperview()
        }
        terminalView.removeFromSuperview()
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        #if targetEnvironment(macCatalyst)
        // Off the window's edge, on the theme's own background.
        let margin: CGFloat = 8
        background = terminalView.observe(\.backgroundColor, options: .initial) { [weak self] view, _ in
            MainActor.assumeIsolated { self?.backgroundColor = view.backgroundColor }
        }
        #else
        let margin: CGFloat = 0
        #endif
        let bottom = avoidsKeyboard ? keyboardLayoutGuide.topAnchor : bottomAnchor
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.leftAnchor.constraint(equalTo: leftAnchor, constant: margin),
            terminalView.rightAnchor.constraint(equalTo: rightAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottom),
        ])
        // In Hebrew and Arabic the rest of the app mirrors, but the terminal
        // must not: the server addresses columns from the left. See
        // Localization/LeftToRight.swift. The constraints above are left/right
        // for the same reason.
        pinLeftToRightForTerminalContent()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let terminal else { return }
        if window != nil {
            if terminal.window == nil { adopt(terminal) }
        } else if terminal.superview === self {
            Self.home(for: terminal, leaving: self)?.adopt(terminal)
        }
    }

    /// Another container on screen that wants this terminal, if any.
    static func home(for terminal: TerminalView, leaving: TerminalHostContainer) -> TerminalHostContainer? {
        all.allObjects.last { $0 !== leaving && $0.terminal === terminal && $0.window != nil }
    }
}

/// The full multi-session terminal surface: a tab strip over the active
/// session's terminal, accessory key bar, snippet runner, and host-key notice.
struct SessionTabsView: View {
    @Bindable var manager: SessionManager
    @Query(sort: \Snippet.label) private var snippets: [Snippet]
    @Query(sort: \Host.label) private var hosts: [Host]
    @State private var barWidth: CGFloat = 0
    @State private var leadingWidth: CGFloat = 0
    @State private var trailingWidth: CGFloat = 0
    @State private var showingHostPicker = false
    @State private var assistantSession: TerminalSession?
    @State private var themingSession: TerminalSession?
    @State private var filesSession: TerminalSession?
    @State private var glassesKeyboardUp = false
    @State private var glassesFocusRequest = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if let session = manager.active {
                    if manager.isGlassesMode {
                        GlassesPhoneContent(session: session, manager: manager,
                                            focusRequest: glassesFocusRequest,
                                            keyboardUp: $glassesKeyboardUp)
                    } else {
                        sessionContent(session)
                    }
                } else {
                    Spacer()
                }
            }
        }
        // Keyboard avoidance is handled in UIKit by TerminalHostView.
        .ignoresSafeArea(.keyboard)
        // Unplugged while typing: the terminal is back on the phone, so it gets
        // the keyboard directly rather than waiting for a tap.
        .onChange(of: manager.isGlassesMode) { _, glasses in
            guard !glasses, glassesKeyboardUp, let session = manager.active else { return }
            glassesKeyboardUp = false
            DispatchQueue.main.async { _ = session.terminalView.becomeFirstResponder() }
        }
        .alert("Verify Host Key", isPresented: hostKeyPresented,
               presenting: manager.active?.pendingHostKey) { pending in
            Button(pending.storedFingerprint == nil ? "Accept" : "Accept Changed Key",
                   role: pending.storedFingerprint == nil ? nil : .destructive) {
                pending.resume(true)
                manager.active?.pendingHostKey = nil
            }
            Button("Reject", role: .cancel) {
                pending.resume(false)
                manager.active?.pendingHostKey = nil
            }
        } message: { pending in
            Text(hostKeyMessage(pending))
        }
        .sheet(isPresented: $showingHostPicker) {
            NewSessionPicker(hosts: hosts) { host in
                manager.open(host)
                showingHostPicker = false
            }
        }
        .sheet(item: $assistantSession) { session in
            AssistantView(model: session.assistant, host: session.host,
                          secretStore: manager.secretStore)
            .macSheetSize()
        }
        .sheet(item: $themingSession) { session in
            ThemePickerSheet(session: session).macSheetSize()
        }
        .sheet(item: $filesSession) { session in
            FilesBrowserView(host: session.host, secretStore: session.secretStore,
                             modelContext: session.modelContext)
            .macSheetSize()
        }
    }

    /// The chip is centred over the whole bar, so it may only use twice the
    /// gap between the centre and the wider of the two button clusters;
    /// otherwise a long name (plus the key-exchange shield) runs into them.
    private var chipMaxWidth: CGFloat {
        guard barWidth > 0 else { return 220 }
        let room = barWidth - 2 * max(leadingWidth, trailingWidth) - 8
        return max(80, min(260, room))
    }

    /// Compact header: the active session's chip centered (carrying its own
    /// close button), the AI assistant on the leading edge, and new-session,
    /// snippets, files, theme and minimise trailing. A slim tab chip row
    /// appears only when more than one session is open.
    private var topBar: some View {
        VStack(spacing: 6) {
            ZStack {
                if let active = manager.active {
                    activeSessionChip(active)
                        .frame(maxWidth: chipMaxWidth)
                } else {
                    Text("Terminal").font(.headline).foregroundStyle(.white)
                }

                HStack(spacing: 12) {
                    HStack(spacing: 12) {
                        // AI sits on the leading edge, opposite the chip's close
                        // button. Trailing, it landed hard against that red ✕ —
                        // a frequently-tapped control touching a destructive one.
                        if let session = manager.active, AIAvailability.shared.isAvailable {
                            Button {
                                // Drop the terminal's keyboard first: a sheet
                                // presented under an already-visible keyboard gets
                                // no keyboard notification, so its input bar would
                                // lay out (covered) behind it. Whoever holds the
                                // keyboard: the terminal, or in glasses mode the
                                // phone's TerminalKeyboardProxy.
                                (session.terminalView.inputAccessoryView as? KeyBarView)?
                                    .dismissKeyboard()
                                assistantSession = session
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .accessibilityLabel("AI Assistant")
                        }
                        // Leading rather than trailing: five glyphs on the right
                        // ran into the centred session chip.
                        if manager.isGlassesMode, !glassesKeyboardUp, manager.active != nil {
                            Button { glassesFocusRequest &+= 1 } label: {
                                Image(systemName: "keyboard")
                            }
                            .accessibilityLabel("Show Keyboard")
                        }
                        // There's no terminal on the phone to long-press for
                        // Paste. The system's button reads the clipboard without a
                        // permission prompt each time.
                        if manager.isGlassesMode, let session = manager.active {
                            PasteButton(payloadType: String.self) { strings in
                                guard let text = strings.first else { return }
                                Task { @MainActor in session.terminalView.paste(text: text) }
                            }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.circle)
                            .disabled(session.status != .connected)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { leadingWidth = $0 }
                    Spacer()
                    HStack(spacing: 12) {
                        Button { showingHostPicker = true } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("New Session")
                        if !snippets.isEmpty, let session = manager.active {
                            Menu {
                                ForEach(snippets) { snippet in
                                    Button(snippet.label) { session.run(snippet) }
                                }
                            } label: {
                                Image(systemName: "text.badge.plus")
                            }
                            .disabled(session.status != .connected)
                        }
                        if let session = manager.active, !manager.isGlassesMode {
                            Button { filesSession = session } label: {
                                Image(systemName: "folder")
                            }
                            .accessibilityLabel("Browse Files")
                        }
                        if manager.isGlassesMode {
                            glassesControls
                        }
                        if let session = manager.active {
                            Button { themingSession = session } label: {
                                ThemeWheelIcon()
                            }
                            .accessibilityLabel("Terminal Theme")
                            .disabled(session.status != .connected)
                        }
                        Button { manager.minimize() } label: {
                            Image(systemName: "chevron.down")
                        }
                        .accessibilityLabel("Minimize")
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trailingWidth = $0 }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }

            if manager.sessions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(manager.sessions) { session in
                            tabChip(session)
                        }
                    }
                }
            }
        }
        .tint(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black)
    }

    /// Glasses mode's stand-in for pinch-zoom (there's no pinching the
    /// glasses). The menu stays open between taps so it can step several sizes
    /// at once. Its partner, Show Keyboard, sits on the leading edge.
    private var glassesControls: some View {
        Menu {
            ControlGroup {
                Button {
                    manager.setGlassesFontSize(manager.glassesFontSize - 1)
                } label: {
                    Label("Smaller Text on Glasses", systemImage: "textformat.size.smaller")
                }
                .disabled(manager.glassesFontSize <= TerminalZoom.minSize)
                Button {
                    manager.setGlassesFontSize(manager.glassesFontSize + 1)
                } label: {
                    Label("Larger Text on Glasses", systemImage: "textformat.size.larger")
                }
                .disabled(manager.glassesFontSize >= TerminalZoom.maxSize)
            }
            .menuActionDismissBehavior(.disabled)
        } label: {
            Image(systemName: "textformat.size")
        }
        .accessibilityLabel("Text Size on Glasses")
    }

    /// The active session as a bordered pill: name plus the red close button
    /// right beside it.
    private func activeSessionChip(_ session: TerminalSession) -> some View {
        let border = Color(red: 0.3, green: 0.85, blue: 1.0)
        return HStack(spacing: 6) {
            // How the keys were exchanged, in front of the name: a shield
            // icon that opens a small explanation when tapped.
            if session.status == .connected {
                KeyExchangeBadge(session: session)
            }
            Text(session.title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            closeButton(session, size: .body)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Capsule().fill(.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(border.opacity(0.8), lineWidth: 1.5))
    }

    /// A plain red dot, in the theme wheel's red. The label is spelled out
    /// because a bare circle leaves VoiceOver nothing to describe — the ✕ it
    /// replaced carried its own "Close" description.
    private func closeButton(_ session: TerminalSession, size: Font) -> some View {
        Button { manager.close(session) } label: {
            Image(systemName: "circle.fill")
                .font(size)
                .foregroundStyle(ThemeWheelIcon.red)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Session")
    }

    private func tabChip(_ session: TerminalSession) -> some View {
        let isActive = session.id == manager.activeID
        return HStack(spacing: 6) {
            closeButton(session, size: .footnote)
            Text(session.title)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier("session-tab")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: 160)
        .background(isActive ? Color.gray.opacity(0.45) : Color.gray.opacity(0.18), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { manager.activeID = session.id }
    }

    @ViewBuilder
    private func sessionContent(_ session: TerminalSession) -> some View {
        ZStack {
            TerminalHostView(terminalView: session.terminalView)
            SessionStatusView(session: session, manager: manager)
            if session.status == .connected {
                ZoomControlsView(session: session)
                    .id(session.id)
            }
        }
    }

    private var hostKeyPresented: Binding<Bool> {
        Binding(get: { manager.active?.pendingHostKey != nil },
                set: { presented in
                    // Dismissed without a choice counts as rejection.
                    if !presented, let pending = manager.active?.pendingHostKey {
                        pending.resume(false)
                        manager.active?.pendingHostKey = nil
                    }
                })
    }

    private func hostKeyMessage(_ pending: PendingHostKey) -> String {
        var lines: [String] = []
        if let stored = pending.storedFingerprint {
            lines.append(String(localized: "⚠️ This key is DIFFERENT from the one you previously trusted:"))
            lines.append(String(localized: "was \(stored)"))
            lines.append(String(localized: "Only accept if you expected this change."))
            lines.append("")
        }
        lines.append("\(pending.info.address):\(pending.info.port)  (\(pending.info.keyType))")
        lines.append(pending.info.fingerprint ?? String(localized: "Fingerprint unavailable for this key type"))
        return lines.joined(separator: "\n")
    }

}

/// The theme picker's icon: one circle cut into three equal wedges, red then
/// green then blue. The colours are muted so the button sits quieter than the
/// white symbols beside it, but stay light enough to read on the black bar.
private struct ThemeWheelIcon: View {
    /// A disabled Button dims a text/symbol label by restyling its foreground,
    /// which leaves these explicit fills untouched — so dim them by hand.
    @Environment(\.isEnabled) private var isEnabled

    /// Matches the optical size of the toolbar's SF Symbols.
    private let diameter: CGFloat = 17

    // Spelled out because SwiftTerm exports a `Color` of its own.
    /// Shared with the session close buttons, which are dots in this same red.
    static let red = SwiftUI.Color(red: 0.70, green: 0.24, blue: 0.24)

    private static let wedges: [SwiftUI.Color] = [
        red,
        Color(red: 0.22, green: 0.55, blue: 0.31),
        Color(red: 0.24, green: 0.40, blue: 0.76),
    ]

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2
            for (index, color) in Self.wedges.enumerated() {
                let start = Angle.degrees(Double(index) * 120 - 90)
                var wedge = Path()
                wedge.move(to: center)
                wedge.addArc(center: center, radius: radius,
                             startAngle: start, endAngle: start + .degrees(120),
                             clockwise: false)
                wedge.closeSubpath()
                context.fill(wedge, with: .color(color))
                // Stroking in the bar's own colour cuts a visible gap along the
                // two radii; the outer arc's share of the stroke is invisible
                // against the same black.
                context.stroke(wedge, with: .color(.black), lineWidth: 1)
            }
        }
        .frame(width: diameter, height: diameter)
        .opacity(isEnabled ? 1 : 0.35)
    }
}

/// Picks a host to open as an additional session without closing existing ones.
private struct NewSessionPicker: View {
    let hosts: [Host]
    let onSelect: (Host) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if hosts.isEmpty {
                    ContentUnavailableView("No Hosts", systemImage: "server.rack",
                                           description: Text("Add a host on the Connections tab first."))
                } else {
                    List(hosts) { host in
                        Button {
                            onSelect(host)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.label).font(.headline)
                                Text("\(host.identity?.username ?? "—")@\(host.address)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
