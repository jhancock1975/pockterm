import SwiftUI
import SwiftData
import SwiftTerm

/// One live SSH session: owns its engine and a persistent `TerminalView` so it
/// keeps running (and retains scrollback) while another tab is on screen.
@MainActor
@Observable
final class TerminalSession: Identifiable, HostKeyDeciding {
    enum Status: Equatable {
        case connecting
        case connected
        case failed(String)
        case closed
        case idleDisconnected
        /// The connection dropped and Pockterm is getting it back. `attempt`
        /// counts from 1.
        case reconnecting(attempt: Int)
        /// The connection dropped and is not coming back on its own: either
        /// reconnecting is off for this host or every attempt failed.
        case connectionLost
    }

    let id = UUID()
    let host: Host
    let secretStore: SecretStore
    let modelContext: ModelContext
    let engine = SSHEngine()
    let terminalView: TerminalView

    /// Session-local font size: seeded from resolved settings, mutated live by
    /// pinch-zoom, and never written back to the model (zoom is session-only).
    var currentFontSize: Int = 14

    /// The un-zoomed size for this session: the resolved size captured at
    /// session start. Reset returns `currentFontSize` to this value. Like
    /// `currentFontSize`, it is session-only and never persisted.
    let baselineFontSize: Int

    /// True while this session's terminal is on the glasses. The text size
    /// then comes from `glassesFontSize` instead of the phone's zoom.
    private(set) var isGlassesMode = false
    private(set) var glassesFontSize = GlassesTextSize.defaultSize

    /// The size the terminal is drawn at right now.
    var displayedFontSize: Int { isGlassesMode ? glassesFontSize : currentFontSize }

    /// Moves this session in or out of glasses mode, or changes the glasses
    /// size. Leaving hands caret focus-tracking back to the terminal itself,
    /// which TerminalKeyboardProxy turns off while it holds the keyboard.
    func setGlassesMode(_ on: Bool, fontSize: Int) {
        guard on != isGlassesMode || fontSize != glassesFontSize else { return }
        isGlassesMode = on
        glassesFontSize = fontSize
        if !on { terminalView.caretViewTracksFocus = true }
        (terminalView.inputAccessoryView as? KeyBarView)?.scrollsLocally = on
        applyAppearance()
    }

    var title: String
    /// The key exchange this session's SSH connection negotiated, such as
    /// `mlkem768x25519-sha256`. nil until connected. For a mosh session this is
    /// the SSH leg, which signs in and starts mosh-server.
    private(set) var keyExchange: String?
    var keyExchangeKind: KeyExchangeKind { PostQuantum.classify(keyExchange) }
    /// Assign through `setStatus` — the caret has to be kept in step with it.
    private(set) var status: Status = .connecting
    var pendingHostKey: PendingHostKey?
    /// Set by SessionManager.open so agent tools can open further sessions.
    weak var sessionManager: SessionManager?

    private let proxy = TerminalDelegateProxy()
    private var lineTracker = TypedLineTracker()
    private var _assistant: AssistantModel?
    private var _files: FilesBrowserModel?
    private var zoomStartSize: Int = 14
    private var lastActivityAt = Date()
    private var lastCols = 80
    private var lastRows = 24
    private var keepAliveTimer: Timer?
    private var holdSeconds = 0
    /// Declines DEC private mode 69 on the way in; see `MarginModeFilter` for
    /// the SwiftTerm defect it works around. Stateful across reads, so it must
    /// live as long as the session.
    private var marginFilter = MarginModeFilter()
    /// Set by `disconnect()`. A session the user closed never reconnects.
    private var userDisconnected = false
    private var reconnectTask: Task<Void, Never>?
    /// Bumped for every shell opened, so the close of a shell that has
    /// already been replaced by a reconnect is not taken for the new one's.
    private var shellGeneration = 0
    /// Where tmux is on the host, once a probe has found it.
    private var tmuxPath: String?
    /// Set once the "tmux isn't installed" notice has been shown, so it is
    /// shown once per session rather than on every reconnect.
    private var tmuxNoticeShown = false
    /// The tmux session this session's shell was last seen inside, whoever
    /// started it: the app (Reopen in tmux) or the user typing `tmux attach`.
    /// A reconnect goes back to it.
    private var lastTmuxSession: Reconnect.TmuxSession?
    private var tmuxTrackTask: Task<Void, Never>?

    /// The mosh session carrying this terminal, for hosts with Use Mosh on.
    /// The SSH engine then only signs in, starts mosh-server, and serves
    /// exec (tmux, the assistant); keystrokes and the screen go over mosh.
    private var mosh: MoshClient?
    private var moshWatchTimer: Timer?
    private var moshStartedAt = Date()
    /// Seconds since mosh last heard from the server, once that passes 5 s;
    /// nil while it's in touch. Shown over the terminal, as mosh does.
    private(set) var moshSilentSeconds: Int?
    var isMosh: Bool { mosh != nil }
    /// The terminal's scrollback before mosh turned it off, to restore.
    private var scrollbackBeforeMosh: Int?

    /// This session's AI assistant, created on first use so the transcript
    /// survives closing and reopening the assistant sheet.
    var assistant: AssistantModel {
        if let _assistant { return _assistant }
        let created = AssistantModel(session: self, secretStore: secretStore,
                                     modelContext: modelContext)
        _assistant = created
        return created
    }

    /// This session's file browser for glasses mode, created on first use.
    /// It lives with the session rather than the view: the view comes and goes
    /// with every tab switch and minimise, and taking the SFTP connection down
    /// with it cut off any upload or download in flight.
    var files: FilesBrowserModel {
        if let _files { return _files }
        let created = FilesBrowserModel(host: host, secretStore: secretStore,
                                        modelContext: modelContext)
        _files = created
        return created
    }

    init(host: Host, secretStore: SecretStore, modelContext: ModelContext) {
        self.host = host
        self.secretStore = secretStore
        self.modelContext = modelContext
        self.title = host.label
        self.terminalView = PocktermTerminalView()
        let resolvedSize = EffectiveHostSettings.resolve(host: host).fontSize
        self.currentFontSize = resolvedSize
        self.baselineFontSize = resolvedSize
        terminalView.terminalDelegate = proxy
        if CaretBlink.disabled {
            let terminal = terminalView.getTerminal()
            terminalView.cursorStyleChanged(source: terminal, newStyle: terminal.options.cursorStyle)
        }
        terminalView.inputAccessoryView = KeyBarView(terminalView: terminalView)
        proxy.onInput = { [weak self] bytes in self?.handleInput(bytes) }
        proxy.onSize = { [weak self] cols, rows in
            guard let self else { return }
            self.lastCols = cols; self.lastRows = rows
            if let mosh = self.mosh {
                mosh.resize(columns: cols, rows: rows)
            } else {
                Task { await self.engine.resize(cols: cols, rows: rows) }
            }
        }
        applyAppearance()

        let pinch = UIPinchGestureRecognizer(target: proxy, action: #selector(TerminalDelegateProxy.handlePinch(_:)))
        pinch.delegate = proxy
        proxy.onPinch = { [weak self] recognizer in self?.handlePinch(recognizer) }
        terminalView.addGestureRecognizer(pinch)
    }

    /// The one way session state changes, so the caret can follow it.
    private func setStatus(_ new: Status) {
        guard new != status else { return }
        status = new
        applyCaretLiveness()
    }

    /// Stops the caret blinking once the far end can no longer take a
    /// keystroke, and starts it again if the session comes back.
    ///
    /// A blinking caret is the universal sign of a prompt waiting for input.
    /// Left running over a shell that has exited, a connection that failed, or
    /// an idle disconnect, it invites you to type into nothing and wonder why
    /// the server is ignoring you — which is exactly the confusion this app
    /// exists to avoid. The caret stays on screen, steady, so it still marks
    /// where the output stopped.
    ///
    /// `cursorStyleChanged` restyles the caret view without touching
    /// `options.cursorStyle`, so the emulator keeps its own idea of the shape
    /// and a DECSCUSR the server sent earlier is not lost.
    private func applyCaretLiveness() {
        let terminal = terminalView.getTerminal()
        let requested = terminal.options.cursorStyle
        terminalView.cursorStyleChanged(
            source: terminal,
            newStyle: status.acceptsInput ? requested : requested.steady)
    }

    /// Resolves this host's effective appearance and applies it to the
    /// terminal view (font + full ANSI palette + native fg/bg/cursor).
    func applyAppearance() {
        let s = EffectiveHostSettings.resolve(host: host)
        let theme = TerminalTheme.theme(id: s.themeID)
        let fontID = TerminalFont.font(id: s.fontID).id
        let size = CGFloat(displayedFontSize)
        terminalView.font = UIFont(name: fontID, size: size)
            ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        if theme.ansi.count == 16 { terminalView.installColors(theme.ansi) }
        terminalView.nativeForegroundColor = TerminalTheme.uiColor(theme.foreground)
        terminalView.nativeBackgroundColor = TerminalTheme.uiColor(theme.background)
        terminalView.backgroundColor = TerminalTheme.uiColor(theme.background)
        terminalView.caretColor = TerminalTheme.uiColor(theme.cursor)
    }

    /// Change this session's theme live and persist it as the host's default.
    /// `id == nil` clears the host override so the theme resolves from the
    /// group/global default again. Applies immediately via the existing
    /// appearance path — no reconnect. Does not touch font or size.
    func setTheme(id: String?) {
        host.themeID = id
        try? modelContext.save()
        applyAppearance()
    }

    func handleInput(_ bytes: [UInt8]) {
        lastActivityAt = .now
        sendToShell(bytes)
        if let finished = lineTracker.consume(bytes) {
            recordHistory(finished)
        }
    }

    func sendKeys(_ bytes: [UInt8]) {
        sendToShell(bytes)
    }

    private func sendToShell(_ bytes: [UInt8]) {
        if let mosh {
            mosh.send(Data(bytes))
        } else {
            Task { await engine.send(bytes) }
        }
    }

    private func recordHistory(_ command: String) {
        let hostID = host.id
        let existing = (try? modelContext.fetch(FetchDescriptor<CommandHistory>(
            predicate: #Predicate { $0.hostID == hostID && $0.command == command }))) ?? []
        if let entry = existing.first {
            entry.count += 1
            entry.lastUsedAt = .now
        } else {
            modelContext.insert(CommandHistory(hostID: hostID, command: command))
        }
        try? modelContext.save()
    }

    func run(_ snippet: Snippet) {
        sendKeys(Array((snippet.command + "\n").utf8))
    }

    func start() async {
        userDisconnected = false
        do {
            try await connectAndOpenShell(isReconnect: false)
        } catch {
            setStatus(.failed(ConnectionErrorText.describe(error)))
        }
    }

    /// Connects, opens the shell, and sets the session up as live. Shared by
    /// the first connection and every reconnect.
    private func connectAndOpenShell(isReconnect: Bool) async throws {
        let creds: SSHCredentials
        switch HostConnection.credentials(for: host, secretStore: secretStore) {
        case .failure(let message):
            throw CredentialsError(message: message)
        case .success(let resolved):
            creds = resolved
        }
        host.lastConnectedAt = .now

        try await connectCheckingHostKey { [engine] validate in
            try await engine.connect(creds, onHostKey: validate)
        }
        keyExchange = await engine.negotiatedKeyExchange
        HostConnection.recordKeyExchange(keyExchange, on: host)
        shellGeneration += 1
        let generation = shellGeneration
        // The terminal's real size, not a guess. This used to open every
        // shell at a hard-coded 80x24: SwiftTerm reports its size through
        // proxy.onSize during layout, which is before the shell exists, so
        // nothing ever corrected it and the server kept formatting for 80
        // columns. Anything full-screen — top, vim, htop — then wrapped
        // every line on a display that is nearer 46 columns, which is the
        // exact garbling this app exists to avoid. The keep-alive tick did
        // eventually send the true size, but minutes later.
        if host.useMosh {
            try await startMosh(address: creds.host, idleHours: host.moshIdleHours,
                                ports: host.moshPorts, generation: generation)
        } else {
        try await engine.openShell(
            cols: lastCols, rows: lastRows,
            environment: [Reconnect.tagName: id.uuidString],
            onOutput: { [weak self] bytes in
                Task { @MainActor in
                    guard let self else { return }
                    // Server output counts as activity: a streaming session
                    // (tail -f, top) is in use and must not be idle-disconnected.
                    self.lastActivityAt = .now
                    self.terminalView.feed(byteArray: ArraySlice(self.marginFilter.filter(bytes)))
                }
            },
            onClose: { [weak self] end in
                Task { @MainActor in
                    guard let self, generation == self.shellGeneration else { return }
                    self.shellEnded(end)
                }
            })
        }
        if isReconnect { markReconnected() }
        setStatus(.connected)
        lastActivityAt = .now
        let settings = ConnectionSettings.single(in: modelContext)
        holdSeconds = EffectiveHostSettings.resolveKeepAlive(
            host: host, globalDefault: settings.defaultKeepAliveSeconds)
        // mosh keeps itself alive, and has no idle limit of its own.
        if mosh == nil { startKeepAliveTimer() }
        let resumed = await enterTmux(
            wanted: EffectiveHostSettings.resolveReconnect(host: host, settings: settings).tmuxAttach,
            isReconnect: isReconnect, generation: generation)
        // Back inside a tmux session that was already running, the startup
        // snippet has already run there. Anything else — a plain shell, or a
        // tmux session that had to be made afresh because the old one is
        // gone (a server reboot) — is a fresh start and gets it again.
        if let startup = host.startupSnippet, !startup.isEmpty, !resumed {
            sendKeys(Array((startup + "\n").utf8))
        }
    }

    private var autoReconnect: Bool {
        EffectiveHostSettings.resolveReconnect(
            host: host, settings: ConnectionSettings.single(in: modelContext)).autoReconnect
    }

    private func shellEnded(_ end: ShellEnd) {
        keepAliveTimer?.invalidate(); keepAliveTimer = nil
        tmuxTrackTask?.cancel(); tmuxTrackTask = nil
        switch Reconnect.response(to: end, wasConnected: status == .connected,
                                  userDisconnected: userDisconnected,
                                  autoReconnect: autoReconnect) {
        case .reconnect: beginReconnecting()
        case .showConnectionLost: setStatus(.connectionLost)
        case .showClosed: setStatus(.closed)
        case .ignore: break
        }
    }

    /// Starts reconnecting from the first attempt. Also what the Reconnect
    /// button does once the automatic attempts have run out.
    func beginReconnecting() {
        reconnectTask?.cancel()
        userDisconnected = false
        keepAliveTimer?.invalidate(); keepAliveTimer = nil
        setStatus(.reconnecting(attempt: 1))
        reconnectTask = Task { [weak self] in await self?.reconnectLoop() }
    }

    private func reconnectLoop() async {
        var attempt = 1
        while let delay = Reconnect.delay(beforeAttempt: attempt) {
            setStatus(.reconnecting(attempt: attempt))
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, !userDisconnected else { return }
            // Let go of whatever is left of the dead connection first.
            await engine.disconnect()
            guard !Task.isCancelled, !userDisconnected else { return }
            do {
                try await connectAndOpenShell(isReconnect: true)
                return
            } catch let error as CredentialsError {
                setStatus(.failed(error.message))
                return
            } catch let error as EnclaveKeyError {
                // Face ID cancelled or the key invalidated: another attempt
                // would only put the same prompt up again.
                setStatus(.failed(ConnectionErrorText.describe(error)))
                return
            } catch HostKeyError.rejected {
                // The user turned the server's key down; trying again would
                // only ask again.
                setStatus(.failed(HostKeyError.rejected.localizedDescription))
                return
            } catch {
                attempt += 1
            }
        }
        setStatus(.connectionLost)
    }

    /// Checks a session that may have died quietly: after the app comes back
    /// to the foreground, or when the network changes under it. A connection
    /// can be dead with neither end having noticed, so a session that still
    /// says `connected` is asked whether it answers.
    func checkConnection() async {
        if let mosh {
            guard status == .connected else { return }
            // The network changed or the app woke: mosh carries on from a new
            // socket. The SSH side is only needed for exec, so bring it back
            // quietly if it died.
            mosh.roam()
            if !(await engine.isResponsive()), self.mosh === mosh {
                await engine.disconnect()
                if case .success(let creds) = HostConnection.credentials(for: host, secretStore: secretStore) {
                    try? await connectCheckingHostKey { [engine] validate in
                        try await engine.connect(creds, onHostKey: validate)
                    }
                }
            }
            return
        }
        switch status {
        case .connected:
            guard !(await engine.isResponsive()) else { return }
            guard status == .connected, !userDisconnected else { return }
            if autoReconnect { beginReconnecting() } else { setStatus(.connectionLost) }
        case .connectionLost:
            if autoReconnect { beginReconnecting() }
        default:
            break
        }
    }

    /// Puts the screen back in a state a fresh shell can draw on, and marks
    /// where the old session ended. A drop can come in the middle of vim or
    /// htop, which leaves the alternate screen, mouse reporting and the like
    /// switched on, so this is a soft reset (DECSTR) and a return to the main
    /// screen. Scrollback is kept.
    /// Back to the main screen, then a soft reset (DECSTR), in that order.
    /// Leaving the alternate screen restores the saved cursor, and SwiftTerm
    /// 1.20.0 restores line wrapping with it: off, if nothing was saved. The
    /// other way round, every later line ran on in the last column instead
    /// of wrapping, which over mosh garbled any screen with a long line.
    static let resetScreenModes = "\u{1B}[?1049l\u{1B}[!p"

    private func markReconnected() {
        let note = String(localized: "Reconnected")
        terminalView.feed(text: Self.resetScreenModes + "\r\n\u{1B}[2m[\(note)]\u{1B}[0m\r\n")
    }

    /// Puts the new shell into tmux where that is wanted. After a reconnect
    /// that is the tmux session the shell was last in, if it still exists;
    /// otherwise the `pockterm` session when Reopen in tmux is on. Then keeps
    /// watch on which tmux session the shell is in.
    ///
    /// Returns whether a reconnect went back into a tmux session that was
    /// still running, which is when the startup snippet must not run again.
    private func enterTmux(wanted: Bool, isReconnect: Bool, generation: Int) async -> Bool {
        if tmuxPath == nil {
            // Thrown means the probe never got an answer; that says nothing
            // about tmux, so it is asked again on the next connect.
            if let output = try? await engine.exec(Reconnect.tmuxProbeCommand) {
                tmuxPath = Reconnect.tmuxPath(probeOutput: output)
                if tmuxPath == nil, wanted, !tmuxNoticeShown {
                    tmuxNoticeShown = true
                    let note = String(localized: "tmux isn't installed on this host, so this is a plain shell.")
                    terminalView.feed(text: "\r\n\u{1B}[2m[\(note)]\u{1B}[0m\r\n")
                }
            }
        }
        guard let path = tmuxPath, generation == shellGeneration else { return false }
        var resumed = false
        if isReconnect, let session = lastTmuxSession,
           await tmuxSessionExists(session, path: path) {
            sendKeys(Array((Reconnect.attachCommand(session: session) + "\n").utf8))
            resumed = true
        } else if wanted {
            resumed = isReconnect
                ? await tmuxSessionExists(.init(socket: nil, name: "pockterm"), path: path) : false
            sendKeys(Array((Reconnect.tmuxCommand + "\n").utf8))
        }
        if !resumed { lastTmuxSession = nil }
        trackTmux(path: path, generation: generation)
        return resumed
    }

    /// Asks tmux whether `session` is still there. No answer counts as yes,
    /// so a slow server still gets the reattach it would have had before.
    private func tmuxSessionExists(_ session: Reconnect.TmuxSession, path: String) async -> Bool {
        guard let output = try? await engine.exec(
            Reconnect.hasSessionCommand(tmuxPath: path, session: session)) else { return true }
        return Reconnect.sessionExists(hasSessionOutput: output)
    }

    /// Asks the host every few seconds which tmux session holds this shell's
    /// client, so a drop at any moment knows where to go back to. A failed
    /// ask changes nothing: it is most likely the connection going down,
    /// which is exactly when the last answer must survive.
    private func trackTmux(path: String, generation: Int) {
        tmuxTrackTask?.cancel()
        let command = Reconnect.trackCommand(tmuxPath: path, tag: id.uuidString)
        tmuxTrackTask = Task { [weak self] in
            // Give a typed tmux command time to attach before the first look.
            try? await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                guard let self, generation == self.shellGeneration,
                      self.status == .connected else { return }
                if let output = try? await self.engine.exec(command),
                   !Task.isCancelled, generation == self.shellGeneration,
                   self.status == .connected {
                    self.lastTmuxSession = Reconnect.trackedSession(output: output)
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func disconnect() async {
        userDisconnected = true
        stopMosh(tellServer: true)
        reconnectTask?.cancel(); reconnectTask = nil
        tmuxTrackTask?.cancel(); tmuxTrackTask = nil
        keepAliveTimer?.invalidate(); keepAliveTimer = nil
        await engine.disconnect()
        await _files?.disconnect()
    }

    // MARK: Mosh

    /// Starts mosh-server over the signed-in SSH engine and moves the
    /// terminal onto it.
    private func startMosh(address: String, idleHours: Int, ports: String,
                           generation: Int) async throws {
        stopMosh(tellServer: true)
        let session = try await MoshBootstrap.start(over: engine, portRange: ports,
                                                  idleTimeout: max(idleHours, 0) * 3600)
        let client = try MoshClient(host: address, port: session.port, key: session.key)
        // mosh's first screen update is drawn on a blank screen in its
        // default state, so ours has to be one.
        terminalView.feed(text: Self.resetScreenModes + "\u{1B}[H\u{1B}[2J")
        // No scrollback: mosh syncs only the visible screen and redraws it
        // in place, so whatever lands in scrollback is junk. And it showed:
        // SwiftTerm draws the scrollback line above the top row into the
        // sliver of the view left over above it, which read as a wrong
        // first line after the keyboard was hidden and shown in tmux.
        if scrollbackBeforeMosh == nil {
            scrollbackBeforeMosh = terminalView.getTerminal().options.scrollback
        }
        terminalView.changeScrollback(nil)
        // In order, so on the main queue rather than a Task per update.
        client.onHostBytes = { [weak self] bytes in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, generation == self.shellGeneration else { return }
                    self.lastActivityAt = .now
                    self.terminalView.feed(byteArray: ArraySlice(self.marginFilter.filter(Array(bytes))))
                }
            }
        }
        client.onClosed = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, generation == self.shellGeneration else { return }
                    self.moshEnded()
                }
            }
        }
        client.start(columns: lastCols, rows: lastRows)
        mosh = client
        moshStartedAt = .now
        moshSilentSeconds = nil
        moshWatchTimer?.invalidate()
        moshWatchTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchMosh(port: session.port) }
        }
    }

    /// Once a second: how long since the server was heard, and whether it
    /// was ever heard at all. No first reply means UDP isn't getting through,
    /// which a blank screen would never explain.
    private func watchMosh(port: UInt16) {
        guard let mosh, status == .connected else { return }
        guard let ms = mosh.millisecondsSinceContact() else {
            if Date().timeIntervalSince(moshStartedAt) > 10 {
                stopMosh(tellServer: true)
                setStatus(.failed(String(localized: "No reply from mosh-server on UDP port \(String(port)). Check that the host's firewall lets UDP ports 60000–61000 in.")))
                Task { await engine.disconnect() }
            }
            return
        }
        let silent = ms >= 5000 ? Int(ms / 1000) : nil
        if silent != moshSilentSeconds { moshSilentSeconds = silent }
    }

    private func moshEnded() {
        stopMosh(tellServer: false)
        tmuxTrackTask?.cancel(); tmuxTrackTask = nil
        setStatus(.closed)
        Task { await engine.disconnect() }
    }

    private func stopMosh(tellServer: Bool) {
        moshWatchTimer?.invalidate(); moshWatchTimer = nil
        moshSilentSeconds = nil
        guard let mosh else { return }
        self.mosh = nil
        if let lines = scrollbackBeforeMosh {
            terminalView.changeScrollback(lines)
            scrollbackBeforeMosh = nil
        }
        if tellServer { mosh.shutdown() } else { mosh.stop() }
    }

    private func startKeepAliveTimer() {
        keepAliveTimer?.invalidate()
        guard holdSeconds > 0 else { return }   // Off = today's behavior
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(KeepAlive.interval),
                                              repeats: true) { [weak self] _ in
            Task { @MainActor in self?.keepAliveTick() }
        }
    }

    private func keepAliveTick() {
        guard status == .connected else { return }
        let idle = Int(Date().timeIntervalSince(lastActivityAt))
        if KeepAlive.shouldIdleDisconnect(idleSeconds: idle, holdSeconds: holdSeconds) {
            keepAliveTimer?.invalidate(); keepAliveTimer = nil
            setStatus(.idleDisconnected)
            Task { await engine.disconnect() }
            return
        }
        // Not yet at the limit: emit real SSH traffic (a window-change at the
        // current size) so the server/NAT does not drop the idle session.
        Task { await engine.resize(cols: lastCols, rows: lastRows) }
    }

    /// Session-only pinch-to-zoom: mutates `currentFontSize` live within the
    /// clamped range and never writes back to `Host` settings.
    private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            zoomStartSize = currentFontSize
        case .changed:
            let size = TerminalZoom.clamped(base: zoomStartSize, scale: recognizer.scale)
            if size != currentFontSize {
                currentFontSize = size
                applyAppearance()
            }
        default:
            break
        }
    }

    /// True when the live session size differs from the un-zoomed baseline.
    /// Drives the reset control's visibility.
    var isZoomed: Bool { currentFontSize != baselineFontSize }

    /// Session-only: step the text size up or down by `points`, clamped to the
    /// legible band. The Mac's Zoom In / Zoom Out menu items use this.
    func zoom(by points: Int) {
        let size = min(TerminalZoom.maxSize, max(TerminalZoom.minSize, currentFontSize + points))
        guard size != currentFontSize else { return }
        currentFontSize = size
        applyAppearance()
    }

    /// Session-only: return the terminal to its baseline size and reflow.
    /// No-op when already at baseline. Never writes back to `Host`.
    func resetZoom() {
        guard currentFontSize != baselineFontSize else { return }
        currentFontSize = baselineFontSize
        applyAppearance()
    }
}

/// Credentials that could not be resolved. Retrying will not fix them.
private struct CredentialsError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// NSObject delegate bridge so the `@MainActor` session can receive SwiftTerm
/// callbacks through plain closures.
final class TerminalDelegateProxy: NSObject, TerminalViewDelegate {
    var onInput: (([UInt8]) -> Void)?
    var onSize: ((Int, Int) -> Void)?
    var onPinch: ((UIPinchGestureRecognizer) -> Void)?

    func send(source: TerminalView, data: ArraySlice<UInt8>) { onInput?(Array(data)) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { onSize?(newCols, newRows) }
    func scrolled(source: TerminalView, position: Double) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    /// OSC 52: a program copying to the clipboard. tmux does this when you
    /// select with the mouse, and so do editors and Herdr over SSH; without it
    /// their copies never reach the phone.
    func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8), !text.isEmpty else { return }
        UIPasteboard.general.string = text
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        onPinch?(recognizer)
    }
}

/// Allows the pinch recognizer to run simultaneously with SwiftTerm's own
/// pan/tap gestures (selection, scroll) instead of suppressing them.
extension TerminalDelegateProxy: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}
