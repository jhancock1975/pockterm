import Testing
import Foundation
import Crypto
import NIOCore
import NIOSSH
@testable import pockterm

private func publicBlob(ofLine line: String) -> [UInt8] {
    Array(Data(base64Encoded: String(line.split(separator: " ")[1]))!)
}

private func fields(_ line: String) -> String {
    line.split(separator: " ").prefix(2).joined(separator: " ")
}

@Test func fixtureKeyDerivesTheStoredPublicKey() throws {
    let key = try PostQuantumKey.parse(PostQuantumFixtures.key, passphrase: nil)
    #expect(key.pub.openSSHLine(comment: "") == fields(PostQuantumFixtures.publicLine))
    #expect(key.pub.raw.count == 1344)
}

@Test func importAcceptsTheFixtureKey() throws {
    let imported = try PrivateKeyImport.parse(PostQuantumFixtures.key, passphrase: nil, comment: "c")
    #expect(imported.keyType == "ssh-mldsa44-ed25519")
    #expect(imported.isEncrypted == false)
    #expect(imported.publicKeyOpenSSH == fields(PostQuantumFixtures.publicLine) + " c")
}

@Test func passphraseKeyUnlocksWithBcrypt() throws {
    let key = try PostQuantumKey.parse(PostQuantumFixtures.encryptedKey, passphrase: "correct horse")
    #expect(key.pub.openSSHLine(comment: "") == fields(PostQuantumFixtures.encryptedPublicLine))

    let imported = try PrivateKeyImport.parse(PostQuantumFixtures.encryptedKey,
                                              passphrase: "correct horse", comment: "c")
    #expect(imported.isEncrypted)
}

@Test func passphraseKeyRefusesMissingOrWrongPassphrase() {
    #expect(throws: PrivateKeyImportError.needsPassphrase) {
        try PrivateKeyImport.parse(PostQuantumFixtures.encryptedKey, passphrase: nil, comment: "c")
    }
    #expect(throws: PrivateKeyImportError.wrongPassphrase) {
        try PrivateKeyImport.parse(PostQuantumFixtures.encryptedKey, passphrase: "wrong", comment: "c")
    }
}

@Test func signAndVerifyRoundTrip() throws {
    let key = try MLDSA44Ed25519.PrivateKey.generate()
    let data = Array("the session id and the rest".utf8)
    let signature = try key.signature(for: data)
    #expect(key.pub.isValidSignature(signature, for: data))
    #expect(try #require(signature as? MLDSA44Ed25519.Signature).raw.count == 2484)
}

@Test func tamperedDataFailsVerification() throws {
    let key = try MLDSA44Ed25519.PrivateKey.generate()
    let signature = try key.signature(for: Array("original".utf8))
    #expect(!key.pub.isValidSignature(signature, for: Array("0riginal".utf8)))
}

@Test func tamperedEitherHalfFailsVerification() throws {
    let key = try MLDSA44Ed25519.PrivateKey.generate()
    let data = Array("both halves must verify".utf8)
    let good = try #require(try key.signature(for: data) as? MLDSA44Ed25519.Signature)
    // One byte in the ML-DSA half, then one in the Ed25519 half.
    for position in [100, MLDSA44Ed25519.mldsaSignatureBytes + 10] {
        var raw = good.raw
        raw[position] ^= 0x01
        let bad = try #require(MLDSA44Ed25519.Signature(raw: raw))
        #expect(!key.pub.isValidSignature(bad, for: data))
    }
}

@Test func anotherKeysSignatureFailsVerification() throws {
    let a = try MLDSA44Ed25519.PrivateKey.generate()
    let b = try MLDSA44Ed25519.PrivateKey.generate()
    let data = Array("x".utf8)
    #expect(!b.pub.isValidSignature(try a.signature(for: data), for: data))
}

/// The pieces of the SSHSIG armour OpenSSH writes: the key and signature it
/// carries, and what is needed to rebuild the data that was signed.
private struct SSHSig {
    let publicBlob: [UInt8]
    let namespace: [UInt8]
    let hashAlgorithm: [UInt8]
    let type: String
    let signature: [UInt8]

    init(armoured: String) throws {
        let body = armoured.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        var reader = SSHWire.Reader(Array(try #require(Data(base64Encoded: body))))
        let skipped = reader.skip(6)   // "SSHSIG"
        let version = reader.uint32()
        let blob = reader.string()
        let ns = reader.string()
        let reserved = reader.string()
        let hash = reader.string()
        let wrapped = reader.string()
        #expect(skipped)
        #expect(version == 1)
        #expect(reserved?.isEmpty == true)
        var inner = SSHWire.Reader(try #require(wrapped))
        let typeBytes = inner.string()
        let sigBytes = inner.string()
        publicBlob = try #require(blob)
        namespace = try #require(ns)
        hashAlgorithm = try #require(hash)
        type = String(decoding: try #require(typeBytes), as: UTF8.self)
        signature = try #require(sigBytes)
    }

    func signedData(for message: [UInt8]) -> [UInt8] {
        Array("SSHSIG".utf8) + SSHWire.string(namespace) + SSHWire.string([])
            + SSHWire.string(hashAlgorithm) + SSHWire.string(Array(SHA512.hash(data: message)))
    }
}

@Test func signatureMadeByOpenSSHVerifies() throws {
    let sig = try SSHSig(armoured: PostQuantumFixtures.msgSig)
    #expect(sig.type == "ssh-mldsa44-ed25519")
    #expect(sig.signature.count == 2484)

    var blob = SSHWire.Reader(sig.publicBlob)
    _ = blob.string()
    let keyBytes = blob.string()
    let rawKey = try #require(keyBytes)
    let pub = try #require(MLDSA44Ed25519.PublicKey(raw: rawKey))
    #expect(pub.openSSHBlob == publicBlob(ofLine: PostQuantumFixtures.publicLine))

    let signature = try #require(MLDSA44Ed25519.Signature(raw: sig.signature))
    let message = Array(PostQuantumFixtures.message.utf8)
    #expect(pub.isValidSignature(signature, for: sig.signedData(for: message)))
    // It is the answer for this exact message only.
    #expect(!pub.isValidSignature(signature, for: sig.signedData(for: Array("known answer message".utf8))))
}

@Test func keyGeneratedHereReadsBackIdentically() throws {
    let gen = try KeyManager.generatePostQuantum(comment: "t@pockterm")
    #expect(gen.keyType == "ssh-mldsa44-ed25519")
    #expect(gen.privateKeyPEM.hasPrefix(PrivateKeyImport.openSSHBegin))
    #expect(gen.publicKeyOpenSSH.hasSuffix(" t@pockterm"))
    #expect(PostQuantumKey.isPostQuantumKey(gen.privateKeyPEM))

    let back = try PostQuantumKey.parse(gen.privateKeyPEM, passphrase: nil)
    #expect(back.pub.openSSHLine(comment: "t@pockterm") == gen.publicKeyOpenSSH)

    let signature = try back.signature(for: Array("m".utf8))
    #expect(back.pub.isValidSignature(signature, for: Array("m".utf8)))
}

@Test func seedsThatDoNotReproduceThePublicKeyAreRejected() throws {
    let key = try MLDSA44Ed25519.PrivateKey.generate()
    let pem = PostQuantumKey.serialize(key, comment: "c")
    let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
    var bytes = Array(try #require(Data(base64Encoded: body)))
    let at = try #require(bytes.firstRange(of: key.seeds)?.lowerBound)
    bytes[at] ^= 0xFF
    let broken = "-----BEGIN OPENSSH PRIVATE KEY-----\n\(Data(bytes).base64EncodedString())\n-----END OPENSSH PRIVATE KEY-----\n"
    #expect(throws: PrivateKeyImportError.malformed) {
        try PrivateKeyImport.parse(broken, passphrase: nil, comment: "c")
    }
    #expect(throws: MLDSA44Ed25519Error.publicKeyMismatch) {
        try PostQuantumKey.parse(broken, passphrase: nil)
    }
}

@Test func truncatedFilesAreRejectedNotCrashed() throws {
    let body = PostQuantumFixtures.key.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
    let bytes = Array(try #require(Data(base64Encoded: body)))
    for length in [0, 5, 15, 20, 40, 100, 1500, bytes.count - 20] {
        let cut = "-----BEGIN OPENSSH PRIVATE KEY-----\n\(Data(bytes.prefix(length)).base64EncodedString())\n-----END OPENSSH PRIVATE KEY-----"
        #expect(throws: (any Error).self) {
            try PostQuantumKey.parse(cut, passphrase: nil)
        }
    }
}

@Test func wrongSizedWireValuesAreRejected() {
    var buffer = ByteBuffer()
    buffer.writeInteger(UInt32(10))
    buffer.writeBytes([UInt8](repeating: 0, count: 10))
    var copy = buffer
    #expect(throws: (any Error).self) { try MLDSA44Ed25519.PublicKey.read(from: &buffer) }
    #expect(throws: (any Error).self) { try MLDSA44Ed25519.Signature.read(from: &copy) }
}

@Test func bcryptPBKDFMatchesTheKnownVector() throws {
    // The vector every bcrypt_pbkdf port checks: "password", salt "salt",
    // 4 rounds, 32 bytes.
    let out = try #require(BcryptPBKDF.derive(password: Array("password".utf8), salt: Array("salt".utf8),
                                              length: 32, rounds: 4))
    #expect(out.map { String(format: "%02x", $0) }.joined()
            == "5bbf0cc293587f1c3635555c27796598d47e579071bf427e9d8fbe842aba34d9")
}

// MARK: Against a live OpenSSH 10.6+ sshd

/// Logs in with a post-quantum key through the real connection code
/// (`SSHEngine`, `SSHCredentials`, `SSHAlgorithms.pockterm`). Skips cleanly
/// when nothing listens on 127.0.0.1:2298. To run it, start an sshd there with
/// `PubkeyAcceptedAlgorithms ssh-mldsa44-ed25519`, `PasswordAuthentication no`
/// and an AuthorizedKeysFile holding the fixture's public key, and set
/// `POCKTERM_PQ_USER` to the account that owns it (`TEST_RUNNER_POCKTERM_PQ_USER`
/// when run through xcodebuild). Authorize `PostQuantumFixtures.publicLine`.
@Test @MainActor func fixtureKeyLogsInToOpenSSH() async throws {
    guard sshReachable(host: "127.0.0.1", port: 2298),
          let user = ProcessInfo.processInfo.environment["POCKTERM_PQ_USER"] else { return }
    let engine = SSHEngine()
    let creds = SSHCredentials(host: "127.0.0.1", port: 2298, username: user,
                               auth: .openSSHKey(pem: PostQuantumFixtures.key, passphrase: nil))
    try await engine.connect(creds) { _ in true }
    let out = try await engine.exec("echo pq-$((6*7))")
    await engine.disconnect()
    #expect(out.contains("pq-42"))
}

@Test @MainActor func passphraseFixtureKeyLogsInToOpenSSH() async throws {
    guard sshReachable(host: "127.0.0.1", port: 2298),
          let user = ProcessInfo.processInfo.environment["POCKTERM_PQ_USER"] else { return }
    let engine = SSHEngine()
    let creds = SSHCredentials(host: "127.0.0.1", port: 2298, username: user,
                               auth: .openSSHKey(pem: PostQuantumFixtures.encryptedKey,
                                                 passphrase: "correct horse"))
    try await engine.connect(creds) { _ in true }
    let out = try await engine.exec("echo pq-$((6*7))")
    await engine.disconnect()
    #expect(out.contains("pq-42"))
}

/// A key made by `KeyManager`, as the Keychain screen makes it, authorized on
/// the fly by appending to the file named in `POCKTERM_PQ_AUTHKEYS`.
@Test @MainActor func generatedKeyLogsInToOpenSSH() async throws {
    let env = ProcessInfo.processInfo.environment
    guard sshReachable(host: "127.0.0.1", port: 2298),
          let user = env["POCKTERM_PQ_USER"], let file = env["POCKTERM_PQ_AUTHKEYS"] else { return }
    let gen = try KeyManager.generatePostQuantum(comment: "generated@pockterm")
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: file))
    try handle.seekToEnd()
    try handle.write(contentsOf: Data((gen.publicKeyOpenSSH + "\n").utf8))
    try handle.close()

    let engine = SSHEngine()
    let creds = SSHCredentials(host: "127.0.0.1", port: 2298, username: user,
                               auth: .openSSHKey(pem: gen.privateKeyPEM, passphrase: nil))
    try await engine.connect(creds) { _ in true }
    let out = try await engine.exec("echo pq-$((6*7))")
    await engine.disconnect()
    #expect(out.contains("pq-42"))
}
