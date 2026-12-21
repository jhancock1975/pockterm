import Foundation
import Citadel
import Crypto

nonisolated enum SSHAuth {
    case password(String)
    /// Raw 32-byte Ed25519 seed (as produced by `KeyManager`).
    case ed25519Seed(Data)
    /// An OpenSSH private key the user imported, exactly as they pasted it,
    /// with the passphrase it needs (if any). Kept in its original form rather
    /// than converted on import: Citadel can parse the container but cannot
    /// write one, so re-encoding would mean writing a serialiser to hold a key
    /// we can already read.
    case openSSHKey(pem: String, passphrase: String?)
    /// A Secure Enclave key's blob (see `EnclaveKey`). Using it asks for Face ID.
    case secureEnclaveP256(Data)
}

nonisolated struct SSHCredentials {
    let host: String
    let port: Int
    let username: String
    let auth: SSHAuth
    /// Offer only the post-quantum key exchange (see `PostQuantum.algorithms`).
    var requirePostQuantum = false

    /// The algorithm set for this connection. Shared by the shell, SFTP and
    /// port forwards so they cannot disagree about it.
    func algorithms() throws -> SSHAlgorithms {
        try PostQuantum.algorithms(requirePostQuantum: requirePostQuantum)
    }
}

nonisolated extension SSHCredentials {
    /// The Citadel authentication method these credentials describe. Shared by
    /// every connection owner (shell, SFTP, port forwards) so they cannot
    /// disagree about how a stored secret becomes an auth method. Async
    /// because an enclave key asks for Face ID before it can sign.
    func authenticationMethod() async throws -> SSHAuthenticationMethod {
        switch auth {
        case .password(let password):
            return .passwordBased(username: username, password: password)
        case .ed25519Seed(let seed):
            guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
                throw SSHEngineError.invalidKey
            }
            return .ed25519(username: username, privateKey: key)
        case .openSSHKey(let pem, let passphrase):
            let secret = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            // Citadel's reader does not know this key type, so it is read here
            // and offered through a custom delegate, like an enclave key.
            if PostQuantumKey.isPostQuantumKey(pem) {
                guard let key = try? PostQuantumKey.parse(pem, passphrase: passphrase) else {
                    throw SSHEngineError.invalidKey
                }
                return .custom(EnclaveKeyAuthentication(username: username, key: key.nioKey))
            }
            guard let type = try? SSHKeyDetection.detectPrivateKeyType(from: pem) else {
                throw SSHEngineError.invalidKey
            }
            switch type {
            case .ed25519:
                guard let key = try? Curve25519.Signing.PrivateKey(sshEd25519: pem, decryptionKey: secret) else {
                    throw SSHEngineError.invalidKey
                }
                return .ed25519(username: username, privateKey: key)
            case .rsa:
                guard let key = try? Insecure.RSA.PrivateKey(sshRsa: pem, decryptionKey: secret) else {
                    throw SSHEngineError.invalidKey
                }
                return .rsa(username: username, privateKey: key)
            default:
                throw SSHEngineError.invalidKey
            }
        case .secureEnclaveP256(let blob):
            let key = try await EnclaveKey.unlock(
                blob: blob, reason: String(localized: "Unlock your SSH key to connect."))
            return .custom(EnclaveKeyAuthentication(username: username, key: key))
        }
    }
}
