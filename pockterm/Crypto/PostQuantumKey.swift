import Foundation
import Crypto
import CCryptoBoringSSL
import NIOSSH

/// Reading and writing the OpenSSH private-key container (`openssh-key-v1`)
/// for `ssh-mldsa44-ed25519`. Citadel reads the container only for the key
/// types it can sign with, so a post-quantum key is handled here.
///
/// Generated keys are stored in this form, unencrypted, inside the Keychain
/// (which is what protects them), so that what is in the Keychain is exactly
/// what `ssh-keygen` would have written and can be exported as is.
nonisolated enum PostQuantumKey {
    static let keyType = MLDSA44Ed25519.name

    /// The outer layers of an `openssh-key-v1` file, before decryption.
    struct Container {
        let cipher: String
        let kdf: String
        let kdfOptions: [UInt8]
        let publicKeyBlob: [UInt8]
        let privateSection: [UInt8]

        /// The key type named at the front of the public blob, e.g. `ssh-ed25519`.
        var publicKeyType: String? {
            var reader = SSHWire.Reader(publicKeyBlob)
            return reader.string().map { String(decoding: $0, as: UTF8.self) }
        }
    }

    static func container(from pem: String) -> Container? {
        let body = pem.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("-----") }.joined()
        guard let data = Data(base64Encoded: body) else { return nil }
        let magic = Array("openssh-key-v1\0".utf8)
        var reader = SSHWire.Reader(Array(data))
        guard reader.skip(magic.count), Array(reader.bytes[0..<magic.count]) == magic,
              let cipher = reader.string(), let kdf = reader.string(), let options = reader.string(),
              reader.uint32() == 1,
              let publicBlob = reader.string(), let section = reader.string() else { return nil }
        return Container(cipher: String(decoding: cipher, as: UTF8.self),
                         kdf: String(decoding: kdf, as: UTF8.self),
                         kdfOptions: options, publicKeyBlob: publicBlob, privateSection: section)
    }

    /// True when `pem` is an OpenSSH private key of this type.
    static func isPostQuantumKey(_ pem: String) -> Bool {
        container(from: pem)?.publicKeyType == keyType
    }

    /// Reads the key. Throws `needsPassphrase` / `wrongPassphrase` for an
    /// encrypted file, and `malformed` or `publicKeyMismatch` when the seeds do
    /// not reproduce the public key the file claims.
    static func parse(_ pem: String, passphrase: String?) throws -> MLDSA44Ed25519.PrivateKey {
        guard let container = container(from: pem), container.publicKeyType == keyType else {
            throw MLDSA44Ed25519Error.malformed
        }
        var publicReader = SSHWire.Reader(container.publicKeyBlob)
        guard publicReader.string() != nil, let storedPublic = publicReader.string(),
              storedPublic.count == MLDSA44Ed25519.publicBytes else { throw MLDSA44Ed25519Error.malformed }

        let section: [UInt8]
        if container.cipher == "none" {
            section = container.privateSection
        } else {
            let secret = passphrase.flatMap { $0.isEmpty ? nil : Array($0.utf8) }
            guard let secret else { throw MLDSA44Ed25519Error.needsPassphrase }
            section = try decrypt(container, passphrase: secret)
        }

        var reader = SSHWire.Reader(section)
        guard let check1 = reader.uint32(), let check2 = reader.uint32() else { throw MLDSA44Ed25519Error.malformed }
        guard check1 == check2 else {
            throw container.cipher == "none" ? MLDSA44Ed25519Error.malformed : MLDSA44Ed25519Error.wrongPassphrase
        }
        guard let type = reader.string(), String(decoding: type, as: UTF8.self) == keyType,
              let privatePublic = reader.string(), privatePublic == storedPublic,
              let seeds = reader.string(), seeds.count == MLDSA44Ed25519.seedBytes else {
            throw MLDSA44Ed25519Error.malformed
        }
        return try MLDSA44Ed25519.PrivateKey(seeds: seeds, expectedPublic: storedPublic)
    }

    private static func decrypt(_ container: Container, passphrase: [UInt8]) throws -> [UInt8] {
        let keyLength: Int
        let cipher: OpaquePointer
        switch container.cipher {
        case "aes256-ctr": keyLength = 32; cipher = EVP_aes_256_ctr()
        case "aes192-ctr": keyLength = 24; cipher = EVP_aes_192_ctr()
        case "aes128-ctr": keyLength = 16; cipher = EVP_aes_128_ctr()
        default: throw MLDSA44Ed25519Error.malformed
        }
        let ivLength = 16
        guard container.kdf == "bcrypt" else { throw MLDSA44Ed25519Error.malformed }
        var options = SSHWire.Reader(container.kdfOptions)
        guard let salt = options.string(), let rounds = options.uint32(), rounds > 0, rounds <= 1 << 16,
              let derived = BcryptPBKDF.derive(password: passphrase, salt: salt,
                                               length: keyLength + ivLength, rounds: rounds) else {
            throw MLDSA44Ed25519Error.malformed
        }
        let data = container.privateSection
        guard !data.isEmpty, data.count % 16 == 0 else { throw MLDSA44Ed25519Error.malformed }

        guard let ctx = EVP_CIPHER_CTX_new() else { throw MLDSA44Ed25519Error.malformed }
        defer { EVP_CIPHER_CTX_free(ctx) }
        var out = [UInt8](repeating: 0, count: data.count)
        var produced: Int32 = 0
        let ok = derived.withUnsafeBufferPointer { material in
            EVP_DecryptInit_ex(ctx, cipher, nil, material.baseAddress,
                               material.baseAddress! + keyLength) == 1
                && EVP_DecryptUpdate(ctx, &out, &produced, data, Int32(data.count)) == 1
        }
        guard ok, Int(produced) == data.count else { throw MLDSA44Ed25519Error.malformed }
        return out
    }

    /// The unencrypted `openssh-key-v1` text for a key.
    static func serialize(_ key: MLDSA44Ed25519.PrivateKey, comment: String) -> String {
        var check = [UInt8](repeating: 0, count: 4)
        var generator = SystemRandomNumberGenerator()
        for i in check.indices { check[i] = generator.next() }

        var section = check + check
        section += SSHWire.string(Array(keyType.utf8))
        section += SSHWire.string(key.pub.raw)
        section += SSHWire.string(key.seeds)
        section += SSHWire.string(Array(comment.utf8))
        var pad: UInt8 = 1
        while section.count % 8 != 0 { section.append(pad); pad += 1 }

        var blob = Array("openssh-key-v1\0".utf8)
        blob += SSHWire.string(Array("none".utf8))
        blob += SSHWire.string(Array("none".utf8))
        blob += SSHWire.string([])
        blob += SSHWire.uint32(1)
        blob += SSHWire.string(key.pub.openSSHBlob)
        blob += SSHWire.string(section)

        let encoded = Data(blob).base64EncodedString()
        var lines = ["-----BEGIN OPENSSH PRIVATE KEY-----"]
        var start = encoded.startIndex
        while start < encoded.endIndex {
            let end = encoded.index(start, offsetBy: 70, limitedBy: encoded.endIndex) ?? encoded.endIndex
            lines.append(String(encoded[start..<end]))
            start = end
        }
        lines.append("-----END OPENSSH PRIVATE KEY-----")
        return lines.joined(separator: "\n") + "\n"
    }
}
