import Testing
import Foundation
import NIOCore
import NIOPosix
@testable import pockterm

// Tunnels carrying real traffic, against the throwaway sshd on 127.0.0.1:2223
// (start it with `scripts/reconnect-test-sshd`). Skips when nothing is
// listening. The debug build checks that NIO state is only touched from its own
// event loop, so a tunnel that crosses loops traps here.

/// Where the tunnels lead. A line "echo ..." comes straight back; "send N"
/// answers with N bytes; "bye" answers and ends its side; "count" reads until
/// the client ends its side, then says how many bytes came.
private nonisolated final class TargetHandler: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer
    private var line: [UInt8] = []
    private var counting = false
    private var count = 0

    private func reply(_ context: ChannelHandlerContext, _ bytes: [UInt8]) -> EventLoopFuture<Void> {
        context.writeAndFlush(wrapOutboundOut(ByteBuffer(bytes: bytes)))
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        for byte in unwrapInboundIn(data).readableBytesView {
            if counting { count += 1; continue }
            line.append(byte)
            guard byte == 10 else { continue }
            let words = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            switch words.first {
            case "send":
                _ = reply(context, pattern(Int(words[1])!))
            case "bye":
                _ = reply(context, Array("bye\n".utf8))
                context.close(mode: .output, promise: nil)
            case "count":
                counting = true
            default:
                _ = reply(context, line)
            }
            line = []
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        guard event as? ChannelEvent == .inputClosed else { return }
        if counting { _ = reply(context, Array("\(count)\n".utf8)) }
        context.close(mode: .output, promise: nil)
    }
}

/// Bytes whose order shows: a dropped, repeated or swapped chunk changes them.
private nonisolated func pattern(_ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: ($0 &* 31) ^ ($0 >> 8)) } }

/// A plain blocking client, like any other program on the device.
private nonisolated final class Client: @unchecked Sendable {
    struct Failure: Error { let what: String }
    private let fd: Int32

    init(port: Int) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var limit = timeval(tv_sec: 6, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard ok else { throw Failure(what: "connect") }
    }

    deinit { close(fd) }

    func send(_ bytes: [UInt8]) throws {
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { throw Failure(what: "send stopped at \(sent) of \(bytes.count)") }
            sent += n
        }
    }

    func endInput() { shutdown(fd, SHUT_WR) }

    /// Exactly `count` bytes, or everything up to the end when nil.
    func read(_ count: Int? = nil) throws -> [UInt8] {
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 65536)
        while count.map({ out.count < $0 }) ?? true {
            let n = recv(fd, &chunk, min(chunk.count, count.map { $0 - out.count } ?? chunk.count), 0)
            if n < 0 { throw Failure(what: "nothing more after \(out.count) bytes") }
            if n == 0 { break }
            out += chunk[0..<n]
        }
        return out
    }
}

private nonisolated func exercise(_ connect: @escaping @Sendable () throws -> Client) async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
        DispatchQueue.global().async {
            done.resume(with: Result {
                // Several rounds on one connection, not just the first.
                let chat = try connect()
                for i in 0..<20 {
                    let line = Array("echo \(i)\n".utf8)
                    try chat.send(line)
                    #expect(try chat.read(line.count) == line, "round \(i)")
                }
                // Far more than one read or one SSH window, both ways.
                let size = 6_000_000
                try chat.send(Array("send \(size)\n".utf8))
                #expect(try chat.read(size) == pattern(size))

                let upload = try connect()
                try upload.send(Array("count\n".utf8) + pattern(size))
                upload.endInput()
                #expect(String(decoding: try upload.read(), as: UTF8.self) == "\(size)\n")

                // The far side ending the conversation reaches this side.
                let ended = try connect()
                try ended.send(Array("bye\n".utf8))
                #expect(String(decoding: try ended.read(), as: UTF8.self) == "bye\n")
            })
        }
    }
}

private func withTarget(_ body: (Int, PortForwardService) async throws -> Void) async throws {
    let path = ProcessInfo.processInfo.environment["POCKTERM_RECONNECT_KEY"]
        ?? "/tmp/pockterm-reconnect-sshd/client_ed25519"
    guard sshReachable(host: "127.0.0.1", port: 2223),
          let pem = try? String(contentsOfFile: path, encoding: .utf8) else { return }
    let target = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
        .childChannelInitializer { $0.pipeline.addHandler(TargetHandler()) }
        .bind(host: "127.0.0.1", port: 0).get()
    let service = PortForwardService()
    try await service.connect(
        SSHCredentials(host: "127.0.0.1", port: 2223,
                       username: ProcessInfo.processInfo.environment["POCKTERM_RECONNECT_USER"] ?? "john",
                       auth: .openSSHKey(pem: pem, passphrase: nil))) { _ in true }
    do { try await body(target.localAddress!.port!, service) } catch { Issue.record(error) }
    await service.stop()
    try? await target.close()
}

@Test func localForwardCarriesTraffic() async throws {
    try await withTarget { target, service in
        let port = try await service.startLocal(bindHost: "127.0.0.1", bindPort: 0,
                                                targetHost: "127.0.0.1", targetPort: target)
        try await exercise { try Client(port: port) }
    }
}

@Test func dynamicForwardCarriesTraffic() async throws {
    try await withTarget { target, service in
        let port = try await service.startDynamic(bindHost: "127.0.0.1", bindPort: 0)
        try await exercise {
            let client = try Client(port: port)
            try client.send([5, 1, 0])
            #expect(try client.read(2) == [5, 0])
            try client.send([5, 1, 0, 1, 127, 0, 0, 1, UInt8(target >> 8), UInt8(target & 255)])
            #expect(try client.read(10).prefix(2) == [5, 0])
            return client
        }
        // Everything in one go, as an eager client sends it.
        let eager = try Client(port: port)
        try eager.send([5, 1, 0, 5, 1, 0, 1, 127, 0, 0, 1, UInt8(target >> 8), UInt8(target & 255)] + Array("echo hi\n".utf8))
        #expect(try eager.read(12).prefix(4) == [5, 0, 5, 0])
        #expect(String(decoding: try eager.read(8), as: UTF8.self) == "echo hi\n")
    }
}

/// A port nothing listens on: the client is told, not left waiting.
@Test func forwardToClosedPortEndsTheConnection() async throws {
    try await withTarget { _, service in
        let port = try await service.startLocal(bindHost: "127.0.0.1", bindPort: 0,
                                                targetHost: "127.0.0.1", targetPort: 1)
        let client = try Client(port: port)
        #expect((try? client.read()) == [])
    }
}

@Test func remoteForwardCarriesTraffic() async throws {
    try await withTarget { target, service in
        let port = Int.random(in: 20000...29999)
        try await service.startRemote(bindPort: port, targetHost: "127.0.0.1", targetPort: target)
        for _ in 0..<50 where !sshReachable(host: "127.0.0.1", port: UInt16(port)) {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await exercise { try Client(port: port) }
    }
}

/// The server cannot listen on a port that is taken: the user hears about it
/// instead of seeing the forward as active.
@Test func remoteForwardReportsARefusal() async throws {
    try await withTarget { target, service in
        await #expect(throws: (any Error).self) {
            try await service.startRemote(bindPort: target, targetHost: "127.0.0.1", targetPort: target)
        }
    }
}
