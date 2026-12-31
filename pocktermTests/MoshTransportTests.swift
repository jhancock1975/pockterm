import Testing
import Foundation
@testable import pockterm

private let key = Data((0..<16).map { UInt8($0) })

/// The server's end, built from the same wire pieces, for driving the
/// client transport by hand.
private struct FakeServer {
    let cipher = try! MoshCipher(key: key)
    var sequence: UInt64 = 0
    var fragmentID: UInt64 = 0

    mutating func datagram(old: UInt64, new: UInt64, ack: UInt64, events: [MoshHostEvent],
                           timestamp: UInt16 = 100, reply: UInt16 = MoshPacket.noTimestamp) -> [Data] {
        let inst = MoshInstruction(oldNum: old, newNum: new, ackNum: ack, throwawayNum: 0,
                                   diff: events.isEmpty ? Data() : MoshHostEvent.encode(events))
        let fragments = MoshFragment.split(try! Zlib.compress(inst.encoded), id: fragmentID,
                                           maxContents: 40)
        fragmentID += 1
        return fragments.map { f in
            defer { sequence += 1 }
            return try! cipher.seal(MoshPacket(sequence: sequence, direction: .toClient,
                                               timestamp: timestamp, timestampReply: reply,
                                               payload: f.encoded))
        }
    }

    /// What the client said, decoded.
    func read(_ grams: [Data]) -> (MoshInstruction, [MoshUserEvent], MoshPacket) {
        var assembly = MoshFragmentAssembly()
        var joined: Data?, last: MoshPacket!
        for g in grams {
            last = try! cipher.open(g)
            #expect(last.direction == .toServer)
            joined = assembly.add(MoshFragment(last.payload)!)
        }
        let inst = try! MoshInstruction(try! Zlib.decompress(joined!))
        return (inst, inst.diff.isEmpty ? [] : try! MoshUserEvent.decode(inst.diff), last)
    }
}

@Test func inputIsCoalescedThenSentWithEverythingUnacked() throws {
    var t = try MoshTransport(key: key)
    let server = FakeServer()
    t.queue([.resize(columns: 80, rows: 24)], now: 0)
    #expect(try t.datagramsDue(now: 0).isEmpty)          // coalescing window
    let first = try t.datagramsDue(now: 8)
    let (i1, e1, _) = server.read(first)
    #expect((i1.oldNum, i1.newNum, i1.ackNum) == (0, 1, 0))
    #expect(e1 == [.resize(columns: 80, rows: 24)])

    // More typing before any ack: the next diff still starts from 0, so a
    // lost first datagram costs nothing.
    t.queue([.keystroke(Data("l".utf8))], now: 10)
    t.queue([.keystroke(Data("s".utf8))], now: 11)
    #expect(try t.datagramsDue(now: 20).isEmpty)          // send interval not up
    let (i2, e2, _) = server.read(try t.datagramsDue(now: 300))
    #expect((i2.oldNum, i2.newNum) == (0, 3))
    #expect(e2 == [.resize(columns: 80, rows: 24), .keystroke(Data("l".utf8)),
                   .keystroke(Data("s".utf8))])
}

@Test func anAckMovesTheDiffBaseAndStopsRetransmission() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    t.queue([.keystroke(Data("a".utf8))], now: 0)
    _ = try t.datagramsDue(now: 8)
    // Unacked: retransmitted after the RTO (1 s before any RTT sample).
    #expect(try t.datagramsDue(now: 500).isEmpty)
    #expect(!(try t.datagramsDue(now: 1008)).isEmpty)

    for g in server.datagram(old: 0, new: 0, ack: 1, events: []) {
        _ = try t.receive(g, now: 1100)
    }
    #expect(!t.hasUnackedInput)
    t.queue([.keystroke(Data("b".utf8))], now: 1200)
    let (inst, events, _) = server.read(try t.datagramsDue(now: 1300))
    #expect((inst.oldNum, inst.newNum, inst.throwawayNum) == (1, 2, 1))
    #expect(events == [.keystroke(Data("b".utf8))])
}

@Test func screenDiffsApplyOnlyFromTheStateShown() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    func deliver(_ grams: [Data], now: UInt64) throws -> [MoshHostEvent] {
        var out: [MoshHostEvent] = []
        for g in grams { out += try t.receive(g, now: now) }
        return out
    }
    let a = server.datagram(old: 0, new: 1, ack: 0, events: [.hostBytes(Data("one".utf8))])
    let b = server.datagram(old: 1, new: 2, ack: 0, events: [.hostBytes(Data("two".utf8))])
    let fromNowhere = server.datagram(old: 5, new: 6, ack: 0, events: [.hostBytes(Data("x".utf8))])

    #expect(try deliver(b, now: 0).isEmpty)                 // base 1 not held yet
    #expect(try deliver(a, now: 1) == [.hostBytes(Data("one".utf8))])
    #expect(try deliver(a, now: 2).isEmpty)                 // duplicate
    #expect(try deliver(fromNowhere, now: 3).isEmpty)
    #expect(try deliver(b, now: 4) == [.hostBytes(Data("two".utf8))])
    #expect(t.hostNum == 2)

    // Fragments arrive out of order and still assemble.
    let c = server.datagram(old: 2, new: 3, ack: 0,
                            events: [.hostBytes(Data((0..<400).map { _ in UInt8.random(in: 0...255) }))])
    #expect(c.count > 1)
    #expect(try deliver(c.reversed(), now: 5).count == 1)

    // And the next thing we send acknowledges it, after the ack delay.
    #expect(try t.datagramsDue(now: 5 + 50).isEmpty == false)  // first send ever goes at once
    _ = try deliver(server.datagram(old: 3, new: 4, ack: 0, events: [.hostBytes(Data("!".utf8))]),
                    now: 200)
    #expect(try t.datagramsDue(now: 200 + MoshTransport.ackDelay - 1).isEmpty)
    let (inst, _, _) = server.read(try t.datagramsDue(now: 200 + MoshTransport.ackDelay))
    #expect(inst.ackNum == 4)
}

/// While output streams in there is always a newer datagram. The ack must
/// still go out, or the server keeps diffing from an old state and every
/// diff is dropped (#65).
@Test func steadyOutputDoesNotPutOffTheAck() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    _ = try t.datagramsDue(now: 0)                         // first send ever goes at once
    var oldestUnanswered: UInt64?
    var acks = 0
    for i in UInt64(1)...100 {                             // a frame every 10 ms for 1 s
        let now = i * 10
        for g in server.datagram(old: i - 1, new: i, ack: 0, events: [.hostBytes(Data("x".utf8))]) {
            _ = try t.receive(g, now: now)
        }
        oldestUnanswered = oldestUnanswered ?? now
        #expect(t.nextWakeup(now: now) <= oldestUnanswered! + MoshTransport.ackDelay)
        let sent = try t.datagramsDue(now: now)
        if !sent.isEmpty {
            #expect(server.read(sent).0.ackNum == i)
            acks += 1
            oldestUnanswered = nil
        }
    }
    #expect(acks >= Int(1000 / (MoshTransport.ackDelay + 10)) - 1)
}

@Test func garbageAndReflectedPacketsAreRefused() throws {
    var t = try MoshTransport(key: key)
    #expect(throws: (any Error).self) { try t.receive(Data(repeating: 7, count: 60), now: 0) }
    // Our own datagram bounced back at us has the wrong direction bit.
    t.queue([.keystroke(Data("q".utf8))], now: 0)
    let mine = try t.datagramsDue(now: 8)
    #expect(throws: MoshTransport.ReceiveError.wrongDirection) { try t.receive(mine[0], now: 9) }
    #expect(t.lastHeard == nil)
}

@Test func heartbeatsKeepAnIdleSessionAlive() throws {
    var t = try MoshTransport(key: key)
    t.queue([.resize(columns: 80, rows: 24)], now: 0)
    _ = try t.datagramsDue(now: 8)
    var server = FakeServer()
    for g in server.datagram(old: 0, new: 0, ack: 1, events: []) { _ = try t.receive(g, now: 50) }
    _ = try t.datagramsDue(now: 150)                       // the ack
    #expect(t.nextWakeup(now: 200) == 150 + MoshTransport.heartbeat)
    #expect(try t.datagramsDue(now: 3000).isEmpty)
    #expect(!(try t.datagramsDue(now: 3150)).isEmpty)
}

@Test func timestampEchoesFeedTheRTT() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    t.queue([.keystroke(Data("x".utf8))], now: 1000)
    let sent = try t.datagramsDue(now: 1008)
    let (_, _, packet) = server.read(sent)
    #expect(packet.timestamp == 1008)
    #expect(packet.timestampReply == MoshPacket.noTimestamp)

    // Server echoes our timestamp 120 ms later, and stamps its own.
    for g in server.datagram(old: 0, new: 0, ack: 1, events: [], timestamp: 777,
                             reply: packet.timestamp) {
        _ = try t.receive(g, now: 1128)
    }
    #expect(t.srtt == 120)
    #expect(t.rto == 360)                                  // 120 + 4 × 60
    // Our reply to its timestamp is aged by how long we held it.
    let (_, _, back) = server.read(try t.datagramsDue(now: 1228))
    #expect(back.timestampReply == 777 + 100)
}

@Test func bootstrapReadsThePortAndKey() throws {
    let out = """

    MOSH CONNECT 60004 AAECAwQFBgcICQoLDA0ODw

    mosh-server (mosh 1.4.0) [build mosh 1.4.0]
    Copyright 2012 Keith Winstein <mosh-devel@mit.edu>
    [mosh-server detached, pid = 11677]
    """
    #expect(try MoshBootstrap.parse(out) == .init(port: 60004, key: key))
    #expect(throws: MoshBootstrap.Failure.serverNotInstalled) {
        try MoshBootstrap.parse("POCKTERM-NO-MOSH-SERVER\n[exit status 127]")
    }
    #expect(throws: MoshBootstrap.Failure.noUTF8Locale) {
        try MoshBootstrap.parse("The locale requested by LANG=en_US.UTF-8 isn't available here.\nmosh-server needs a UTF-8 native locale to run.\n[exit status 1]")
    }
    #expect(throws: MoshBootstrap.Failure.unexpected("bind: Address already in use")) {
        try MoshBootstrap.parse("bind: Address already in use\n[exit status 1]")
    }
}

@Test func bootstrapCommandOnlyTakesANumericPortRange() {
    #expect(MoshBootstrap.command(locale: "C.UTF-8", portRange: "60000:60010")
        .hasSuffix("new -s -c 256 -l LANG=C.UTF-8 -p 60000:60010"))
    #expect(MoshBootstrap.command(locale: "C.UTF-8", portRange: "1; rm -rf ~")
        .hasSuffix("-l LANG=C.UTF-8"))
}

@Test func theServerEndingTheSessionIsAcknowledged() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    for g in server.datagram(old: 0, new: 1, ack: 0, events: [.hostBytes(Data("bye".utf8))]) {
        _ = try t.receive(g, now: 0)
    }
    for g in server.datagram(old: 1, new: MoshTransport.shutdownNum, ack: 0, events: []) {
        #expect(try t.receive(g, now: 10).isEmpty)
    }
    #expect(t.peerClosed)
    let (inst, _, _) = server.read(try t.datagramsDue(now: 10))   // first send goes at once
    #expect(inst.ackNum == MoshTransport.shutdownNum)
}

@Test func ourShutdownIsResentUntilTheServerAcknowledges() throws {
    var t = try MoshTransport(key: key)
    var server = FakeServer()
    t.queue([.resize(columns: 80, rows: 24)], now: 0)
    _ = try t.datagramsDue(now: 8)
    t.beginShutdown(now: 20)
    t.queue([.keystroke(Data("late".utf8))], now: 21)               // ignored once closing
    let (first, _, _) = server.read(try t.datagramsDue(now: 20))
    #expect(first.newNum == MoshTransport.shutdownNum)
    #expect(try t.datagramsDue(now: 100).isEmpty)
    let (again, _, _) = server.read(try t.datagramsDue(now: 270))   // resent
    #expect(again.newNum == MoshTransport.shutdownNum)

    for g in server.datagram(old: 0, new: 0, ack: MoshTransport.shutdownNum, events: []) {
        _ = try t.receive(g, now: 300)
    }
    #expect(t.closeAcknowledged)
    #expect(try t.datagramsDue(now: 10_000).isEmpty)
}

@Test func bootstrapCommandSetsTheIdleTimeoutOnlyWhenAsked() {
    let timed = MoshBootstrap.command(locale: "C.UTF-8", idleTimeout: 96 * 3600)
    #expect(timed.contains("MOSH_SERVER_NETWORK_TMOUT=345600 \"$M\" new"))
    #expect(!MoshBootstrap.command(locale: "C.UTF-8").contains("TMOUT"))
}

@Test func portRangeAcceptsOnePortOrARange() {
    #expect(MoshBootstrap.portRange("60001") == "60001")
    #expect(MoshBootstrap.portRange("60001:60010") == "60001:60010")
    #expect(MoshBootstrap.portRange(" 60001 - 60010 ") == "60001:60010")
    #expect(MoshBootstrap.portRange("60001–60010") == "60001:60010")
    #expect(MoshBootstrap.portRange("60005:60005") == "60005")
}

@Test func portRangeRejectsAnythingMoshServerWouldNot() {
    for bad in ["", " ", "0", "65536", "60010:60001", "60001:", ":60001", "1:2:3",
                "abc", "60001;rm -rf ~", "６０００１", "60001 60002", "-1"] {
        #expect(MoshBootstrap.portRange(bad) == nil, "\(bad)")
    }
}

@Test func bootstrapCommandPassesOnlyAValidPortRange() {
    #expect(MoshBootstrap.command(locale: "C.UTF-8", portRange: "60001-60010")
        .hasSuffix("new -s -c 256 -l LANG=C.UTF-8 -p 60001:60010"))
    #expect(!MoshBootstrap.command(locale: "C.UTF-8", portRange: "60001;reboot").contains(" -p "))
    #expect(!MoshBootstrap.command(locale: "C.UTF-8", portRange: "").contains(" -p "))
}

/// Issue #66: a socket that goes quiet for good, without failing, froze the
/// screen. Past two missed heartbeats the client wants a fresh one, and the
/// clock restarts from the new socket, not the last word from the server.
@Test func aSilentServerAsksForAFreshSocket() throws {
    var server = FakeServer()
    var t = try MoshTransport(key: key)
    let limit = MoshTransport.silenceBeforeFreshSocket
    #expect(!t.wantsFreshSocket(now: limit - 1, socketOpenedAt: 0))
    #expect(t.wantsFreshSocket(now: limit, socketOpenedAt: 0))

    _ = try t.receive(server.datagram(old: 0, new: 1, ack: 0, events: [.hostBytes(Data("hi".utf8))])[0],
                      now: 10_000)
    #expect(!t.wantsFreshSocket(now: 10_000 + limit - 1, socketOpenedAt: 0))
    #expect(t.wantsFreshSocket(now: 10_000 + limit, socketOpenedAt: 0))
    // Just replaced: give the new socket its own full allowance.
    #expect(!t.wantsFreshSocket(now: 10_000 + limit, socketOpenedAt: 10_000 + limit))
}

/// Once the session is over there is nothing to wait for, so no new sockets.
@Test func aClosedSessionWantsNoFreshSocket() throws {
    var server = FakeServer()
    var t = try MoshTransport(key: key)
    for g in server.datagram(old: 0, new: MoshTransport.shutdownNum, ack: 0, events: []) {
        _ = try t.receive(g, now: 100)
    }
    #expect(t.peerClosed)
    #expect(!t.wantsFreshSocket(now: 1_000_000, socketOpenedAt: 0))
}
