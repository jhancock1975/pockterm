import Foundation
import Network

/// A live mosh session over UDP: drives `MoshTransport` from a private
/// queue, a socket and a timer. Callbacks arrive on that queue.
///
/// Roaming is `roam()`: a fresh socket (new local port, whatever interface
/// is now up) to the same server port. The server follows the newest
/// authentic source address, so the session carries on.
nonisolated final class MoshClient: @unchecked Sendable {
    let host: String
    let port: UInt16

    /// Terminal output that redraws the screen. Feed it to the terminal in
    /// order.
    var onHostBytes: ((Data) -> Void)?
    /// The server's window size changed.
    var onResize: ((Int, Int) -> Void)?
    /// The server ended the session: the shell exited. Called once.
    var onClosed: (() -> Void)?
    /// Socket trouble, for the UI. The session itself survives it.
    var onNetworkError: ((Error) -> Void)?
    /// Fraction of datagrams, each way, to throw away. For loss tests only.
    var simulatedLoss: Double = 0

    private let queue = DispatchQueue(label: "pockterm.mosh")
    private var transport: MoshTransport
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var stopped = false
    private var reportedClose = false
    private var shutdownDone: (() -> Void)?
    private var socketOpenedAt: UInt64 = 0
    private let clock = ContinuousClock()
    private let origin: ContinuousClock.Instant

    init(host: String, port: UInt16, key: Data) throws {
        self.host = host
        self.port = port
        transport = try MoshTransport(key: key)
        origin = clock.now
    }

    private var now: UInt64 {
        let d = clock.now - origin
        return UInt64(d.components.seconds) * 1000 + UInt64(d.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: Public

    func start(columns: Int, rows: Int) {
        queue.async { [self] in
            openSocket()
            transport.queue([.resize(columns: columns, rows: rows)], now: now)
            pump()
        }
    }

    func send(_ keys: Data) {
        guard !keys.isEmpty else { return }
        queue.async { [self] in
            transport.queue([.keystroke(keys)], now: now)
            pump()
        }
    }

    func resize(columns: Int, rows: Int) {
        queue.async { [self] in
            transport.queue([.resize(columns: columns, rows: rows)], now: now)
            pump()
        }
    }

    func roam() {
        queue.async { [self] in
            guard !stopped else { return }
            openSocket()
            pump(force: true)
        }
    }

    /// Ends the session on the server too, so no mosh-server is left
    /// running there, then stops. `done` runs on the client's queue once the
    /// server has acknowledged, or after 3 s without an answer.
    func shutdown(_ done: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            guard !stopped else { done?(); return }
            if transport.peerClosed { halt(); done?(); return }
            shutdownDone = { done?() }
            transport.beginShutdown(now: now)
            pump()
            queue.asyncAfter(deadline: .now() + 3) { [self] in halt() }
        }
    }

    /// Stops at once, without telling the server.
    func stop() {
        queue.async { [self] in halt() }
    }

    private func halt() {
        guard !stopped else { return }
        stopped = true
        timer?.cancel(); timer = nil
        connection?.cancel(); connection = nil
        shutdownDone?(); shutdownDone = nil
    }

    /// Milliseconds since the server was last heard from, nil before the
    /// first reply. Call from any thread.
    func millisecondsSinceContact() -> UInt64? {
        queue.sync { transport.lastHeard.map { now.elapsed(since: $0) } }
    }

    // MARK: Socket

    private func openSocket() {
        connection?.cancel()
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        let c = NWConnection(host: NWEndpoint.Host(host),
                             port: NWEndpoint.Port(rawValue: port) ?? 60001, using: params)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, c === self.connection else { return }
            if case .failed(let error) = state {
                self.onNetworkError?(error)
                self.openSocket()       // try again on whatever path is up now
            }
        }
        connection = c
        socketOpenedAt = now
        c.start(queue: queue)
        receive(on: c)
    }

    private func receive(on c: NWConnection) {
        c.receiveMessage { [weak self, weak c] data, _, _, error in
            guard let self, let c, c === self.connection, !self.stopped else { return }
            if let data, !data.isEmpty, Double.random(in: 0..<1) >= self.simulatedLoss {
                self.handle(data)
            }
            if error == nil {
                self.receive(on: c)
                return
            }
            // A UDP socket can report one error (an ICMP unreachable while
            // the network changes, say) and deliver nothing after it, while
            // its state stays ready. Stopping here froze the screen for good.
            // A fresh socket is what roaming does anyway; the server follows.
            self.queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self, weak c] in
                guard let self, let c, c === self.connection, !self.stopped else { return }
                self.openSocket()
                self.pump()
            }
        }
    }

    private func handle(_ datagram: Data) {
        // Anything that doesn't authenticate is noise or an attack; drop it.
        guard let events = try? transport.receive(datagram, now: now) else { return }
        for event in events {
            switch event {
            case .hostBytes(let bytes): onHostBytes?(bytes)
            case .resize(let c, let r): onResize?(c, r)
            case .echoAck: break        // for typing prediction, later
            }
        }
        pump()
        if transport.closeAcknowledged { halt(); return }
        if transport.peerClosed && !reportedClose {
            reportedClose = true
            onClosed?()
            // Keep answering a little, in case our ack of its shutdown is lost.
            queue.asyncAfter(deadline: .now() + 2) { [self] in halt() }
        }
    }

    // MARK: Timing

    private func pump(force: Bool = false) {
        guard !stopped, self.connection != nil else { return }
        // One reading of the clock for the whole pass: a second, later one
        // can be past the wakeup and underflow the subtraction.
        let t = now
        if transport.wantsFreshSocket(now: t, socketOpenedAt: socketOpenedAt) {
            openSocket()
        }
        guard let connection = self.connection else { return }
        if let grams = try? transport.datagramsDue(now: t), !grams.isEmpty {
            for g in grams where Double.random(in: 0..<1) >= simulatedLoss {
                connection.send(content: g, completion: .idempotent)
            }
        }
        schedule(after: transport.nextWakeup(now: t) &- t)
    }

    private func schedule(after ms: UInt64) {
        if timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.setEventHandler { [weak self] in self?.pump() }
            t.resume()
            timer = t
        }
        timer?.schedule(deadline: .now() + .milliseconds(Int(max(ms, 1))), leeway: .milliseconds(2))
    }
}
