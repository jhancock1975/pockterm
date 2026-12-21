import Foundation
import Crypto
import CCryptoBoringSSL
import NIOCore
import NIOSSH

/// `ssh-mldsa44-ed25519`: OpenSSH's post-quantum public-key type (10.6 and
/// later). The signature is two signatures over the same message, ML-DSA-44
/// and Ed25519, and both have to verify, so the key is no weaker than Ed25519
/// even if ML-DSA turns out to have a flaw.
///
/// ML-DSA-44 is not in CryptoKit (Apple ships only the larger 65 and 87).
/// swift-crypto, which Citadel already pulls in, carries BoringSSL's
/// implementation of it, so this calls that instead of adding a package or
/// vendoring code. See `docs/superpowers/specs/2026-12-21-mldsa44-keys-design.md`.
///
/// Wire formats, as in OpenSSH's `ssh-mldsa-eddsa.c`:
/// - public key blob: string "ssh-mldsa44-ed25519", string (1312-byte ML-DSA-44
///   key then 32-byte Ed25519 key)
/// - signature: string "ssh-mldsa44-ed25519", string (2420-byte ML-DSA-44
///   signature then 64-byte Ed25519 signature)
/// - private seeds: 32-byte ML-DSA-44 seed then 32-byte Ed25519 seed
nonisolated enum MLDSA44Ed25519 {
    static let name = "ssh-mldsa44-ed25519"

    static let mldsaPublicBytes = 1312
    static let mldsaSignatureBytes = 2420
    static let ed25519PublicBytes = 32
    static let ed25519SignatureBytes = 64
    static let publicBytes = mldsaPublicBytes + ed25519PublicBytes
    static let signatureBytes = mldsaSignatureBytes + ed25519SignatureBytes
    static let seedBytes = 64

    /// Domain-separation label for the composite construction. It is also the
    /// ML-DSA context string.
    private static let label = Array("COMPSIG-MLDSA44-Ed25519-SHA512".utf8)
    private static let prefix = Array("CompositeAlgorithmSignatures2025".utf8)

    /// M' from the composite-signature draft: both algorithms sign this, not
    /// the raw message.
    static func messageRepresentative<D: DataProtocol>(for data: D) -> [UInt8] {
        prefix + label + [0] + Array(SHA512.hash(data: Array(data)))
    }

    // MARK: Public key

    struct PublicKey: NIOSSHPublicKeyProtocol {
        static let publicKeyPrefix = MLDSA44Ed25519.name

        /// 1312 bytes of ML-DSA-44 key followed by 32 bytes of Ed25519 key.
        let raw: [UInt8]

        init?(raw: [UInt8]) {
            guard raw.count == MLDSA44Ed25519.publicBytes else { return nil }
            self.raw = raw
        }

        var rawRepresentation: Data { Data(raw) }

        func write(to buffer: inout ByteBuffer) -> Int {
            buffer.writeInteger(UInt32(raw.count)) + buffer.writeBytes(raw)
        }

        static func read(from buffer: inout ByteBuffer) throws -> PublicKey {
            guard let length = buffer.readInteger(as: UInt32.self),
                  length == UInt32(MLDSA44Ed25519.publicBytes),
                  let bytes = buffer.readBytes(length: Int(length)),
                  let key = PublicKey(raw: bytes) else { throw MLDSA44Ed25519Error.malformed }
            return key
        }

        func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool {
            guard let signature = signature as? Signature else { return false }
            let message = MLDSA44Ed25519.messageRepresentative(for: data)

            var key = MLDSA44_public_key()
            var cbs = CBS()
            let parsed = raw.withUnsafeBufferPointer { bytes -> Bool in
                CBS_init(&cbs, bytes.baseAddress, MLDSA44Ed25519.mldsaPublicBytes)
                return MLDSA44_parse_public_key(&key, &cbs) == 1
            }
            guard parsed else { return false }
            let label = MLDSA44Ed25519.label
            let mldsaOK = signature.raw.withUnsafeBufferPointer { sig in
                MLDSA44_verify(&key, sig.baseAddress, MLDSA44Ed25519.mldsaSignatureBytes,
                               message, message.count, label, label.count) == 1
            }
            guard mldsaOK,
                  let ed = try? Curve25519.Signing.PublicKey(
                    rawRepresentation: raw[MLDSA44Ed25519.mldsaPublicBytes...]) else { return false }
            return ed.isValidSignature(signature.raw[MLDSA44Ed25519.mldsaSignatureBytes...], for: message)
        }

        /// The key as the blob that follows the type name in `authorized_keys`
        /// and `known_hosts`: both strings, name first.
        var openSSHBlob: [UInt8] {
            SSHWire.string(Array(MLDSA44Ed25519.name.utf8)) + SSHWire.string(raw)
        }

        func openSSHLine(comment: String) -> String {
            let line = "\(MLDSA44Ed25519.name) \(Data(openSSHBlob).base64EncodedString())"
            return comment.isEmpty ? line : "\(line) \(comment)"
        }
    }

    // MARK: Signature

    struct Signature: NIOSSHSignatureProtocol {
        static let signaturePrefix = MLDSA44Ed25519.name

        /// 2420 bytes of ML-DSA-44 signature followed by 64 bytes of Ed25519.
        let raw: [UInt8]

        init?(raw: [UInt8]) {
            guard raw.count == MLDSA44Ed25519.signatureBytes else { return nil }
            self.raw = raw
        }

        var rawRepresentation: Data { Data(raw) }

        func write(to buffer: inout ByteBuffer) -> Int {
            buffer.writeInteger(UInt32(raw.count)) + buffer.writeBytes(raw)
        }

        static func read(from buffer: inout ByteBuffer) throws -> Signature {
            guard let length = buffer.readInteger(as: UInt32.self),
                  length == UInt32(MLDSA44Ed25519.signatureBytes),
                  let bytes = buffer.readBytes(length: Int(length)),
                  let signature = Signature(raw: bytes) else { throw MLDSA44Ed25519Error.malformed }
            return signature
        }
    }

    // MARK: Private key

    final class PrivateKey: NIOSSHPrivateKeyProtocol, @unchecked Sendable {
        static let keyPrefix = MLDSA44Ed25519.name

        /// ML-DSA seed then Ed25519 seed. These are the whole private key.
        let seeds: [UInt8]
        private var mldsa = MLDSA44_private_key()
        private let ed25519: Curve25519.Signing.PrivateKey
        let pub: PublicKey

        /// Builds the key from its 64 seed bytes. When `expectedPublic` is
        /// given, the derived public key must equal it, which is how an
        /// imported file is checked for being internally consistent.
        init(seeds: [UInt8], expectedPublic: [UInt8]? = nil) throws {
            guard seeds.count == MLDSA44Ed25519.seedBytes else { throw MLDSA44Ed25519Error.malformed }
            self.seeds = seeds
            let mldsaSeed = Array(seeds[0..<32])
            guard MLDSA44_private_key_from_seed(&mldsa, mldsaSeed, mldsaSeed.count) == 1 else {
                throw MLDSA44Ed25519Error.malformed
            }
            ed25519 = try Curve25519.Signing.PrivateKey(rawRepresentation: seeds[32..<64])

            var derived = MLDSA44_public_key()
            guard MLDSA44_public_from_private(&derived, &mldsa) == 1 else { throw MLDSA44Ed25519Error.malformed }
            var cbb = CBB()
            guard CBB_init(&cbb, MLDSA44Ed25519.mldsaPublicBytes) == 1 else { throw MLDSA44Ed25519Error.malformed }
            defer { CBB_cleanup(&cbb) }
            guard MLDSA44_marshal_public_key(&cbb, &derived) == 1,
                  CBB_len(&cbb) == MLDSA44Ed25519.mldsaPublicBytes else { throw MLDSA44Ed25519Error.malformed }
            let mldsaPublic = Array(UnsafeBufferPointer(start: CBB_data(&cbb), count: CBB_len(&cbb)))
            let raw = mldsaPublic + Array(ed25519.publicKey.rawRepresentation)
            if let expectedPublic, expectedPublic != raw { throw MLDSA44Ed25519Error.publicKeyMismatch }
            guard let pub = PublicKey(raw: raw) else { throw MLDSA44Ed25519Error.malformed }
            self.pub = pub
        }

        static func generate() throws -> PrivateKey {
            var seeds = [UInt8](repeating: 0, count: 32)
            var generator = SystemRandomNumberGenerator()
            for i in seeds.indices { seeds[i] = generator.next() }
            let ed = Curve25519.Signing.PrivateKey()
            return try PrivateKey(seeds: seeds + Array(ed.rawRepresentation))
        }

        var publicKey: NIOSSHPublicKeyProtocol { pub }

        func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
            let message = MLDSA44Ed25519.messageRepresentative(for: data)
            let label = MLDSA44Ed25519.label
            var mldsaSignature = [UInt8](repeating: 0, count: MLDSA44Ed25519.mldsaSignatureBytes)
            guard MLDSA44_sign(&mldsaSignature, &mldsa, message, message.count, label, label.count) == 1 else {
                throw MLDSA44Ed25519Error.signingFailed
            }
            let edSignature = try ed25519.signature(for: message)
            guard let signature = Signature(raw: mldsaSignature + Array(edSignature)) else {
                throw MLDSA44Ed25519Error.signingFailed
            }
            return signature
        }

        var nioKey: NIOSSHPrivateKey { NIOSSHPrivateKey(custom: self) }

        deinit { withUnsafeMutableBytes(of: &mldsa) { OPENSSL_cleanse($0.baseAddress, $0.count) } }
    }
}

nonisolated enum MLDSA44Ed25519Error: Error, Equatable {
    case malformed
    case publicKeyMismatch
    case signingFailed
    case needsPassphrase
    case wrongPassphrase
}

/// Length-prefixed SSH wire helpers.
nonisolated enum SSHWire {
    static func uint32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    static func string(_ bytes: [UInt8]) -> [UInt8] { uint32(bytes.count) + bytes }

    /// A bounds-checked reader: every read returns nil rather than trapping on
    /// a short or hostile file.
    struct Reader {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var remaining: Int { bytes.count - index }

        mutating func uint32() -> Int? {
            guard remaining >= 4 else { return nil }
            defer { index += 4 }
            return bytes[index..<index + 4].reduce(0) { $0 << 8 | Int($1) }
        }

        mutating func string() -> [UInt8]? {
            guard let length = uint32(), length >= 0, remaining >= length else { return nil }
            defer { index += length }
            return Array(bytes[index..<index + length])
        }

        mutating func skip(_ count: Int) -> Bool {
            guard remaining >= count else { return false }
            index += count
            return true
        }
    }
}
