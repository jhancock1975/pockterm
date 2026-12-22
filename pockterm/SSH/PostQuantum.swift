import Foundation
import Citadel
import NIOCore
import NIOSSH

/// How a negotiated key exchange protects the session keys.
nonisolated enum KeyExchangeKind: Equatable, Sendable {
    /// A hybrid that includes a post-quantum KEM, such as
    /// `mlkem768x25519-sha256` or `sntrup761x25519-sha512@openssh.com`.
    case postQuantum
    /// Anything else that was negotiated, such as `curve25519-sha256`.
    case classical
    /// Nothing recorded yet: not connected, or the stack did not say.
    case unknown
}

/// Post-quantum key exchange: what was negotiated, what the OS can do, and the
/// algorithm list that restricts a host to it.
///
/// This enum covers the key exchange only. Post-quantum signatures are
/// separate: see MLDSA44Ed25519 for the ssh-mldsa44-ed25519 login keys
/// added in 1.19.
nonisolated enum PostQuantum {
    /// The OpenSSH name of the hybrid ML-KEM-768 + X25519 exchange.
    static let mlkemName = "mlkem768x25519-sha256"

    static func classify(_ name: String?) -> KeyExchangeKind {
        guard let name = name?.trimmingCharacters(in: .whitespaces).lowercased(),
              !name.isEmpty else { return .unknown }
        if name.hasPrefix("mlkem") || name.hasPrefix("sntrup") { return .postQuantum }
        return .classical
    }

    /// ML-KEM comes from CryptoKit 26, so swift-nio-ssh leaves it out on
    /// older systems and every connection there is classical.
    static var osSupportsPostQuantum: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }

    /// The algorithm list that offers only the ML-KEM hybrid, taken from
    /// the stack's own defaults by name. Empty when this OS has no ML-KEM.
    static func onlyPostQuantum(from available: [any NIOSSHKeyExchangeAlgorithmProtocol.Type])
        -> [any NIOSSHKeyExchangeAlgorithmProtocol.Type] {
        available.filter { type in
            type.keyExchangeAlgorithmNames.contains { $0 == mlkemName }
        }
    }

    /// swift-nio-ssh's default key exchange list on this OS, first choice first.
    static var defaultKeyExchanges: [any NIOSSHKeyExchangeAlgorithmProtocol.Type] {
        SSHClientConfiguration(userAuthDelegate: Stub(), serverAuthDelegate: Stub())
            .keyExchangeAlgorithms
    }

    /// What `SSHEngine` hands Citadel for a host. With `requirePostQuantum`
    /// the key exchange list is replaced by the ML-KEM hybrid alone, so a
    /// server that cannot do it fails the connection instead of falling back.
    /// Throws `PostQuantumError.unsupportedByDevice` when this OS has no ML-KEM.
    static func algorithms(requirePostQuantum: Bool,
                           defaults: [any NIOSSHKeyExchangeAlgorithmProtocol.Type]? = nil) throws -> SSHAlgorithms {
        var algorithms = SSHAlgorithms.pockterm
        guard requirePostQuantum else { return algorithms }
        let only = onlyPostQuantum(from: defaults ?? defaultKeyExchanges)
        guard !only.isEmpty else { throw PostQuantumError.unsupportedByDevice }
        algorithms.keyExchangeAlgorithms = .replace(with: only)
        return algorithms
    }

    /// Wraps a failed connect: when a host requires post-quantum and the
    /// failure is key-exchange negotiation, say so plainly.
    static func translate(_ error: Error, requirePostQuantum: Bool) -> Error {
        guard requirePostQuantum else { return error }
        if let nio = error as? NIOSSHError, nio.type == .keyExchangeNegotiationFailure {
            return PostQuantumError.unsupportedByServer
        }
        return error
    }

    private struct Stub: NIOSSHClientUserAuthenticationDelegate, NIOSSHClientServerAuthenticationDelegate {
        func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                    nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
            nextChallengePromise.succeed(nil)
        }
        func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
            validationCompletePromise.succeed(())
        }
    }
}

nonisolated enum PostQuantumError: Error, LocalizedError, Equatable {
    case unsupportedByServer
    case unsupportedByDevice

    var errorDescription: String? {
        switch self {
        case .unsupportedByServer:
            return String(localized: "This server doesn't support post-quantum key exchange, and this host requires it. The server needs OpenSSH 9.9 or later. Turn off Require Post-quantum on the host to connect anyway.")
        case .unsupportedByDevice:
            return String(localized: "This host requires post-quantum key exchange, which needs iOS 26 or later. Turn off Require Post-quantum on the host to connect.")
        }
    }
}
