import SwiftUI
import SwiftData

/// Owns all open terminal sessions and which one is active. Sessions keep
/// running in the background until explicitly closed.
@MainActor
@Observable
final class SessionManager {
    var sessions: [TerminalSession] = []
    var activeID: TerminalSession.ID?
    /// Terminal hidden while its sessions stay connected. Distinct from having
    /// no sessions, so dismissing the terminal never disconnects anything.
    private(set) var isMinimized = false
    /// Set when the user taps "change setting" on the inactivity screen; the
    /// root observes it, closes the terminal, and navigates to Settings.
    var requestOpenConnectionSettings = false
    let secretStore: SecretStore
    let modelContext: ModelContext
    /// True while an external display is attached: the terminal draws there,
    /// and the phone shows files and the keyboard. Set from ExternalDisplay
    /// by AppContainer.
    private(set) var isGlassesMode = false
    /// The terminal's text size on the glasses, shared by every session.
    private(set) var glassesFontSize: Int
    private let defaults: UserDefaults

    init(secretStore: SecretStore, modelContext: ModelContext,
         defaults: UserDefaults = .standard) {
        self.secretStore = secretStore
        self.modelContext = modelContext
        self.defaults = defaults
        self.glassesFontSize = GlassesTextSize.load(from: defaults)
    }

    var active: TerminalSession? {
        sessions.first { $0.id == activeID }
    }

    /// Drives the terminal's full-screen cover.
    var isTerminalPresented: Bool {
        !sessions.isEmpty && !isMinimized
    }

    /// The live session for a host, if one is already open.
    func session(for host: Host) -> TerminalSession? {
        let hostID = host.id
        return sessions.first { $0.host.id == hostID }
    }

    func open(_ host: Host) {
        let session = TerminalSession(host: host, secretStore: secretStore, modelContext: modelContext)
        session.sessionManager = self
        if isGlassesMode { session.setGlassesMode(true, fontSize: glassesFontSize) }
        sessions.append(session)
        activeID = session.id
        terminalWindow = keyWindow
        isMinimized = false
        Task { await session.start() }
    }

    /// Brings an already-open session back on screen.
    func focus(_ session: TerminalSession) {
        activeID = session.id
        reveal()
    }

    func minimize() {
        guard !sessions.isEmpty else { return }
        isMinimized = true
    }

    func reveal() {
        terminalWindow = keyWindow
        isMinimized = false
    }

    // MARK: - Windows (iPad)

    // An iPad can show the app in more than one window, but a terminal view
    // can only be in one of them. The terminal belongs to the window that was
    // key when it was opened or revealed; the others show the resume bar.

    /// The window most recently made key. Set by each window's root view.
    private(set) var keyWindow: UUID?
    /// The window the terminal is shown in. nil: whichever window is key, or
    /// the only window (iPhone).
    private(set) var terminalWindow: UUID?

    func windowBecameKey(_ window: UUID) {
        keyWindow = window
    }

    func windowClosed(_ window: UUID) {
        if keyWindow == window { keyWindow = nil }
        if terminalWindow == window { terminalWindow = nil }
    }

    /// Brings the terminal on screen in a specific window, taking it from any
    /// other window: the resume bar's tap.
    func reveal(in window: UUID) {
        terminalWindow = window
        isMinimized = false
    }

    private func owns(_ window: UUID) -> Bool {
        (terminalWindow ?? keyWindow ?? window) == window
    }

    func presentsTerminal(in window: UUID) -> Bool {
        isTerminalPresented && owns(window)
    }

    func showsResumeBar(in window: UUID) -> Bool {
        active != nil && (isMinimized || !owns(window))
    }

    func close(_ session: TerminalSession) {
        Task { await session.disconnect() }
        sessions.removeAll { $0.id == session.id }
        if activeID == session.id { activeID = sessions.last?.id }
        if sessions.isEmpty { isMinimized = false }
    }

    func closeAll() {
        for session in sessions { Task { await session.disconnect() } }
        sessions.removeAll()
        activeID = nil
        isMinimized = false
    }

    /// Asks every session whether its connection survived: called when the
    /// app comes back to the foreground and when the network changes.
    func checkConnections() {
        for session in sessions { Task { await session.checkConnection() } }
    }

    func setGlassesMode(_ on: Bool) {
        isGlassesMode = on
        for session in sessions { session.setGlassesMode(on, fontSize: glassesFontSize) }
    }

    func setGlassesFontSize(_ size: Int) {
        let clamped = GlassesTextSize.clamped(size)
        guard clamped != glassesFontSize else { return }
        glassesFontSize = clamped
        GlassesTextSize.save(clamped, to: defaults)
        guard isGlassesMode else { return }
        for session in sessions { session.setGlassesMode(true, fontSize: clamped) }
    }
}
