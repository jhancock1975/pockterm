import Foundation

/// The client half of mosh's state-synchronization protocol, with no I/O and
/// an injected clock (milliseconds, any monotonic origin), so every timing
/// decision can be tested.
///
/// Two numbered streams of states:
/// - **ours**, user input: state N is every event queued up to N. We always
///   diff from the newest state the server has acknowledged, and send all
///   events after it, so a lost datagram is repaired by the next one.
/// - **theirs**, the screen: we hold exactly one screen (the terminal view),
///   so a diff is applied only when it starts from the state we're showing.
///   Others are dropped; the server falls back to diffing from our ack.
nonisolated struct MoshTransport {
    // Tunables, after mosh's own.
    static let ackDelay: UInt64 = 100
    static let heartbeat: UInt64 = 3000
    static let coalesce: UInt64 = 8
    static let maxFragmentContents = 1000

    private let cipher: MoshCipher

    // Our stream.
    private var currentNum: UInt64 = 0
    private var ackedNum: UInt64 = 0
    private var log: [(num: UInt64, events: [MoshUserEvent])] = []
    private var firstPendingAt: UInt64?
    private var lastSentNew: UInt64 = 0

    // Their stream.
    private(set) var hostNum: UInt64 = 0
    private var needAck = false
    private var hostReceivedAt: UInt64 = 0
    private var assembly = MoshFragmentAssembly()

    // Packets.
    private var sequence: UInt64 = 0
    private var fragmentID: UInt64 = 0
    private var lastSend: UInt64?
    private var peerTimestamp: (value: UInt16, at: UInt64)?
    private var highestSeenSequence: UInt64?

    /// Round-trip estimate (RFC 6298 style), from timestamp echoes.
    private(set) var srtt: Double = 1000
    private var rttvar: Double = 500
    private var hasRTTSample = false

    /// When we last got an authentic datagram from the server.
    private(set) var lastHeard: UInt64?

    init(key: Data) throws { cipher = try MoshCipher(key: key) }

    var rto: UInt64 { UInt64(min(max(srtt + 4 * rttvar, 50), 1000)) }
    var sendInterval: UInt64 { UInt64(min(max((srtt / 2).rounded(.up), 20), 250)) }
    var hasUnackedInput: Bool { currentNum > ackedNum }

    // MARK: Input

    mutating func queue(_ events: [MoshUserEvent], now: UInt64) {
        guard !events.isEmpty else { return }
        currentNum += 1
        log.append((currentNum, events))
        if firstPendingAt == nil { firstPendingAt = now }
    }

    // MARK: Receiving

    enum ReceiveError: Error, Equatable { case wrongDirection, unsupportedVersion(UInt32) }

    /// Screen updates to apply, in order. Empty for duplicates, acks, partial
    /// fragments and diffs from a state we don't hold. Throws for datagrams
    /// that don't authenticate, which the caller just drops.
    mutating func receive(_ datagram: Data, now: UInt64) throws -> [MoshHostEvent] {
        let packet = try cipher.open(datagram)
        guard packet.direction == .toClient else { throw ReceiveError.wrongDirection }
        lastHeard = now

        // Timestamps only from packets newer than any seen: a reordered old
        // one would skew the RTT.
        if highestSeenSequence.map({ packet.sequence > $0 }) ?? true {
            highestSeenSequence = packet.sequence
            if packet.timestamp != MoshPacket.noTimestamp {
                peerTimestamp = (packet.timestamp, now)
            }
            if packet.timestampReply != MoshPacket.noTimestamp {
                let r = Double(UInt16(truncatingIfNeeded: now) &- packet.timestampReply)
                if r < 5000 { observeRTT(r) }
            }
        }

        guard let fragment = MoshFragment(packet.payload),
              let joined = assembly.add(fragment) else { return [] }
        let inst = try MoshInstruction(try Zlib.decompress(joined))
        guard inst.protocolVersion == MoshInstruction.version else {
            throw ReceiveError.unsupportedVersion(inst.protocolVersion)
        }

        if inst.ackNum > ackedNum && inst.ackNum <= currentNum {
            ackedNum = inst.ackNum
            log.removeAll { $0.num <= ackedNum }
        }

        // Anything from the server deserves an ack soon, so it stops
        // resending and moves its diff base forward.
        needAck = true
        hostReceivedAt = now
        guard inst.newNum > hostNum, inst.oldNum == hostNum else { return [] }
        let events = try MoshHostEvent.decode(inst.diff)
        hostNum = inst.newNum
        return events
    }

    private mutating func observeRTT(_ r: Double) {
        if !hasRTTSample {
            srtt = r; rttvar = r / 2; hasRTTSample = true
        } else {
            rttvar = 0.75 * rttvar + 0.25 * abs(srtt - r)
            srtt = 0.875 * srtt + 0.125 * r
        }
    }

    // MARK: Sending

    /// Datagrams due now. Call on input, on receive, and at `nextWakeup`.
    mutating func datagramsDue(now: UInt64) throws -> [Data] {
        let sinceSend = lastSend.map { now - $0 }
        var send = false
        if hasUnackedInput {
            if currentNum != lastSentNew {
                // New input: coalesce briefly, and don't outpace the link.
                send = now - (firstPendingAt ?? now) >= Self.coalesce
                    && (sinceSend.map { $0 >= sendInterval } ?? true)
            } else {
                send = sinceSend.map { $0 >= rto } ?? true      // retransmit
            }
        } else if needAck {
            send = now - hostReceivedAt >= Self.ackDelay || sinceSend == nil
        } else {
            send = sinceSend.map { $0 >= Self.heartbeat } ?? true
        }
        guard send else { return [] }
        return try build(now: now)
    }

    /// When `datagramsDue` will next have something to send.
    func nextWakeup(now: UInt64) -> UInt64 {
        guard let lastSend else { return now }
        var t = lastSend + Self.heartbeat
        if hasUnackedInput {
            t = currentNum != lastSentNew
                ? max((firstPendingAt ?? now) + Self.coalesce, lastSend + sendInterval)
                : lastSend + rto
        } else if needAck {
            t = min(t, hostReceivedAt + Self.ackDelay)
        }
        return max(t, now)
    }

    private mutating func build(now: UInt64) throws -> [Data] {
        let events = log.flatMap(\.events)
        let inst = MoshInstruction(
            oldNum: ackedNum, newNum: currentNum, ackNum: hostNum, throwawayNum: ackedNum,
            diff: events.isEmpty ? Data() : MoshUserEvent.encode(events),
            chaff: Data((0..<Int.random(in: 0...16)).map { _ in UInt8.random(in: 0...255) }))
        let fragments = MoshFragment.split(try Zlib.compress(inst.encoded), id: fragmentID,
                                           maxContents: Self.maxFragmentContents)
        fragmentID += 1

        var reply = MoshPacket.noTimestamp
        if let p = peerTimestamp, now - p.at < 1000 {
            reply = p.value &+ UInt16(truncatingIfNeeded: now - p.at)
            if reply == MoshPacket.noTimestamp { reply = 0 }
        }
        peerTimestamp = nil

        var out: [Data] = []
        for f in fragments {
            var ts = UInt16(truncatingIfNeeded: now)
            if ts == MoshPacket.noTimestamp { ts = 0 }
            out.append(try cipher.seal(MoshPacket(sequence: sequence, direction: .toServer,
                                                  timestamp: ts, timestampReply: reply,
                                                  payload: f.encoded)))
            sequence += 1
        }
        lastSend = now
        lastSentNew = currentNum
        firstPendingAt = nil
        needAck = false
        return out
    }
}
