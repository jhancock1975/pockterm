import Foundation
import Citadel
import Crypto
import NIOCore
import NIOPosix
import NIOSSH

/// Owns an SSH connection and a running tunnel (local, dynamic, or remote).
actor PortForwardService {
    private var client: SSHClient?
    private(set) var negotiatedKeyExchange: String?
    private var serverChannel: Channel?
    private var remoteTask: Task<Void, Error>?

    func connect(_ creds: SSHCredentials,
                 onHostKey: @escaping @Sendable (PresentedHostKey) async -> Bool) async throws {
        let method = try await creds.authenticationMethod()
        let validator = CallbackHostKeyValidator(address: creds.host, port: creds.port, decide: onHostKey)
        let algorithms = try creds.algorithms()
        do {
            let connected = try await SSHClient.connect(
                host: creds.host, port: creds.port,
                authenticationMethod: method,
                hostKeyValidator: .custom(validator),
                reconnect: .never,
                algorithms: algorithms)
            client = connected
            nonisolated(unsafe) let unsafeClient = connected
            negotiatedKeyExchange = try? await unsafeClient.negotiatedKeyExchangeAlgorithm()
        } catch {
            throw PostQuantum.translate(error, requirePostQuantum: creds.requirePostQuantum)
        }
    }

    /// Listens on `bindHost:bindPort` and forwards each connection to
    /// `targetHost:targetPort` through the SSH tunnel. Returns the bound port.
    func startLocal(bindHost: String, bindPort: Int,
                    targetHost: String, targetPort: Int) async throws -> Int {
        guard let client else { throw SSHEngineError.notConnected }
        nonisolated(unsafe) let unsafeClient = client
        return try await listen(on: client, bindHost: bindHost, bindPort: bindPort, autoRead: false) { child in
            child.eventLoop.makeCompletedFuture {
                try child.pipeline.syncOperations.addHandler(
                    TunnelOpener { from in
                        try await PortForwardService.openTunnel(
                            from: from, client: unsafeClient, to: .init(host: targetHost, port: targetPort))
                    })
            }
        }
    }

    /// Runs a SOCKS5 proxy on `bindHost:bindPort`; each CONNECT is tunneled.
    func startDynamic(bindHost: String, bindPort: Int) async throws -> Int {
        guard let client else { throw SSHEngineError.notConnected }
        nonisolated(unsafe) let unsafeClient = client
        return try await listen(on: client, bindHost: bindHost, bindPort: bindPort, autoRead: true) { child in
            child.eventLoop.makeCompletedFuture {
                try child.pipeline.syncOperations.addHandler(SOCKS5Handler(client: unsafeClient))
            }
        }
    }

    /// The listener and everything it accepts run on the SSH connection's own
    /// event loop. GlueHandler calls straight across from one channel to the
    /// other, which is only sound when both live on the same loop.
    private func listen(on client: SSHClient, bindHost: String, bindPort: Int, autoRead: Bool,
                        initialize: @escaping @Sendable (Channel) -> EventLoopFuture<Void>) async throws -> Int {
        let server = try await ServerBootstrap(group: client.eventLoop)
            .serverChannelOption(ChannelOptions.backlog, value: 16)
            .childChannelOption(ChannelOptions.autoRead, value: autoRead)
            // A program that has finished sending may still be waiting for the answer.
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .childChannelInitializer(initialize)
            .bind(host: bindHost, port: bindPort).get()
        serverChannel = server
        return server.localAddress?.port ?? bindPort
    }

    /// Asks the server to listen on `bindPort` and forwards inbound connections
    /// to `targetHost:targetPort` on the device side. Returns once the server
    /// has agreed, and throws if it refuses.
    func startRemote(bindPort: Int, targetHost: String, targetPort: Int) async throws {
        guard let client else { throw SSHEngineError.notConnected }
        // Citadel's SSHClient is not Sendable — an upstream omission, not a
        // statement about the type: SSHClientSession and the inbound handler
        // beside it in the same file both declare Sendable. The client is a
        // NIO Channel wrapper whose methods hop to that channel's event loop,
        // and this code has handed it to event-loop callbacks since before
        // strict concurrency. Scoped to the capture rather than conformed
        // @unchecked Sendable, so the assumption stays visible here instead of
        // being asserted for every use of a type we do not own.
        nonisolated(unsafe) let unsafeClient = client
        let (opened, open) = AsyncThrowingStream<Void, Error>.makeStream()
        remoteTask = Task {
            do {
                // Not runRemotePortForward: it reads the SSH channel as plain
                // bytes without unwrapping them, which traps on the first read.
                try await unsafeClient.withRemotePortForward(
                    host: "127.0.0.1", port: bindPort,
                    onOpen: { _ in open.finish() },
                    handleChannel: { inbound, _ in
                        inbound.setOption(ChannelOptions.autoRead, value: false).flatMapThrowing {
                            try inbound.pipeline.syncOperations.addHandlers([
                                SSHChannelBytes(),
                                TunnelOpener { from in
                                    try await ClientBootstrap(group: from.eventLoop)
                                        .channelOption(ChannelOptions.autoRead, value: false)
                                        .channelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
                                        .connect(host: targetHost, port: targetPort).get()
                                },
                            ])
                        }
                    })
            } catch {
                open.finish(throwing: error)
                throw error
            }
        }
        for try await _ in opened {}
    }

    func stop() async {
        remoteTask?.cancel()
        remoteTask = nil
        try? await serverChannel?.close()
        serverChannel = nil
        if let client {
            nonisolated(unsafe) let unsafeClient = client
            try? await unsafeClient.close()
        }
        client = nil
    }

    /// Opens a direct-TCP/IP channel to the target. It does not read until
    /// `splice` turns that on, so nothing the target says first is lost.
    fileprivate nonisolated static func openTunnel(from child: Channel, client: SSHClient,
                                                   to target: SOCKSTarget) async throws -> Channel {
        // See startRemote: the client crosses into an event-loop callback here
        // too, for the same reason and with the same caveat.
        nonisolated(unsafe) let unsafeClient = client
        let origin = try child.remoteAddress ?? SocketAddress(ipAddress: "127.0.0.1", port: 0)
        return try await unsafeClient.createDirectTCPIPChannel(
            using: .init(targetHost: target.host, targetPort: target.port, originatorAddress: origin)
        ) { remote in
            remote.setOption(ChannelOptions.autoRead, value: false)
        }
    }

    /// Joins the two channels, sends `first` to the target ahead of anything
    /// else, and starts reading on both.
    fileprivate nonisolated static func splice(child: Channel, remote: Channel, first: [UInt8] = []) async throws {
        do {
            try await child.eventLoop.submit {
                let (local, far) = GlueHandler.matchedPair()
                try child.pipeline.syncOperations.addHandler(local)
                try remote.pipeline.syncOperations.addHandler(far)
                if !first.isEmpty { remote.writeAndFlush(ByteBuffer(bytes: first), promise: nil) }
            }.get()
            // Reading stays on from here. GlueHandler holds a read back while
            // the other side has more than it can send.
            try await child.setOption(ChannelOptions.autoRead, value: true).get()
            try await remote.setOption(ChannelOptions.autoRead, value: true).get()
            // Unlike a socket, an SSH channel does not start reading by itself
            // when autoRead is switched on.
            child.read()
            remote.read()
            // Gone before the glue was in place to notice.
            if !remote.isActive { child.close(promise: nil) }
            if !child.isActive { remote.close(promise: nil) }
        } catch {
            remote.close(promise: nil)
            throw error
        }
    }
}

/// Opens the other half of a tunnel as soon as an accepted connection is up,
/// and joins the two.
private nonisolated final class TunnelOpener: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer

    private let open: @Sendable (Channel) async throws -> Channel

    init(_ open: @escaping @Sendable (Channel) async throws -> Channel) { self.open = open }

    func channelActive(context: ChannelHandlerContext) {
        let accepted = context.channel
        let open = self.open
        Task {
            do {
                try await PortForwardService.splice(child: accepted, remote: try await open(accepted))
            } catch {
                accepted.close(promise: nil)
            }
        }
        context.fireChannelActive()
    }
}

/// Plain bytes on one side, SSH channel data on the other.
private nonisolated final class SSHChannelBytes: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard message.type == .channel, case .byteBuffer(let bytes) = message.data else { return }
        context.fireChannelRead(wrapInboundOut(bytes))
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        context.write(wrapOutboundOut(.init(type: .channel, data: .byteBuffer(unwrapOutboundIn(data)))),
                      promise: promise)
    }
}

/// Per-connection SOCKS5 front-end for dynamic forwarding: negotiates no-auth,
/// reads the CONNECT target, then opens the tunnel and splices the channels.
nonisolated final class SOCKS5Handler: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private enum State { case greeting, connect, opening, open }
    private var state: State = .greeting
    private var buffer: [UInt8] = []
    private let client: SSHClient

    init(client: SSHClient) { self.client = client }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        // Once the tunnel is up this handler is only passing through.
        if state == .open { context.fireChannelRead(data); return }
        buffer.append(contentsOf: unwrapInboundIn(data).readableBytesView)
        advance(context: context)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        // Hung up in the middle of asking.
        if event as? ChannelEvent == .inputClosed, state == .greeting || state == .connect {
            context.close(promise: nil)
            return
        }
        context.fireUserInboundEventTriggered(event)
    }

    private func advance(context: ChannelHandlerContext) {
        switch state {
        case .greeting:
            guard let ok = SOCKS5.parseGreeting(buffer) else { return }
            let consumed = 2 + Int(buffer[1])
            buffer.removeFirst(min(consumed, buffer.count))
            guard ok else { context.close(promise: nil); return }
            write(context, SOCKS5.greetingReply)
            state = .connect
            if !buffer.isEmpty { advance(context: context) }
        case .connect:
            guard let target = SOCKS5.parseConnect(buffer) else { return }
            buffer.removeFirst(min(SOCKS5.connectLength(buffer), buffer.count))
            state = .opening
            openTunnel(context: context, target: target)
        case .opening, .open:
            break
        }
    }

    private func openTunnel(context: ChannelHandlerContext, target: SOCKSTarget) {
        let child = context.channel
        nonisolated(unsafe) let client = self.client
        nonisolated(unsafe) let handler = self
        // Hold the rest until there is somewhere to send it. A read already
        // under way still lands in `buffer`, which goes out first.
        child.setOption(ChannelOptions.autoRead, value: false).whenFailure { _ in child.close(promise: nil) }
        Task {
            guard let remote = try? await PortForwardService.openTunnel(from: child, client: client, to: target) else {
                child.writeAndFlush(ByteBuffer(bytes: SOCKS5.connectReply(success: false)))
                    .whenComplete { _ in child.close(promise: nil) }
                return
            }
            do {
                let first = try await child.eventLoop.submit {
                    handler.state = .open
                    child.writeAndFlush(ByteBuffer(bytes: SOCKS5.connectReply(success: true)), promise: nil)
                    defer { handler.buffer = [] }
                    return handler.buffer
                }.get()
                try await PortForwardService.splice(child: child, remote: remote, first: first)
            } catch {
                remote.close(promise: nil)
                child.close(promise: nil)
            }
        }
    }

    private func write(_ context: ChannelHandlerContext, _ bytes: [UInt8]) {
        context.writeAndFlush(wrapOutboundOut(ByteBuffer(bytes: bytes)), promise: nil)
    }
}
