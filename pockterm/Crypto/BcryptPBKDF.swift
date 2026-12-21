import Foundation
import Crypto
import CCitadelBcrypt

/// bcrypt_pbkdf, the key-derivation function `ssh-keygen` uses to protect a
/// private key with a passphrase.
///
/// This calls the OpenBSD C implementation that ships in our Citadel fork
/// (`CCitadelBcrypt`, the same code Citadel uses to unlock Ed25519 and RSA
/// keys), rather than a second copy. Citadel's Swift reader only knows the key
/// types it can sign with, so a passphrase-protected post-quantum key is
/// unlocked here. Checked against a key `ssh-keygen -N` wrote and a known-answer
/// vector (see `PostQuantumKeyTests`).
nonisolated enum BcryptPBKDF {

    /// The C code hashes through a function pointer that Citadel sets lazily;
    /// set it ourselves so we never depend on Citadel having run first.
    private static let installSHA512: Void = {
        citadel_set_crypto_hash_sha512 { out, input, length in
            guard let out else { return }
            let digest = SHA512.hash(data: UnsafeRawBufferPointer(start: input, count: Int(length)))
            digest.withUnsafeBytes { out.update(from: $0.bindMemory(to: UInt8.self).baseAddress!, count: 64) }
        }
    }()

    /// Derives `length` bytes. Returns nil for inputs OpenBSD's version refuses.
    static func derive(password: [UInt8], salt: [UInt8], length: Int, rounds: Int) -> [UInt8]? {
        guard rounds >= 1, !password.isEmpty, !salt.isEmpty, length > 0, length <= 1024 else { return nil }
        _ = installSHA512
        var key = [UInt8](repeating: 0, count: length)
        let rc = citadel_bcrypt_pbkdf(password, password.count, salt, salt.count, &key, length, UInt32(rounds))
        return rc == 0 ? key : nil
    }
}
