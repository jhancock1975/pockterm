# Post-quantum user keys: ssh-mldsa44-ed25519

## Intent

OpenSSH 10.6 added `ssh-mldsa44-ed25519`, a user key that signs every login
with both ML-DSA-44 and Ed25519. Pockterm can already use the post-quantum key
exchange; this adds the matching key type so a login is post-quantum too. It
can be generated in the app, or imported from `ssh-keygen -t mldsa44-ed25519`
(unencrypted or with a passphrase).

## Approach (A2)

ML-DSA-44 is not in CryptoKit. swift-crypto, already linked through Citadel,
contains BoringSSL's ML-DSA-44. The app calls it directly through
`CCryptoBoringSSL` (`MLDSA44_private_key_from_seed`, `_public_from_private`,
`_marshal_public_key`, `_parse_public_key`, `_sign`, `_verify`). The Ed25519
half is CryptoKit. No vendored code, no new package, no pin change. See
`docs/dependency-policy.md` for what a swift-crypto bump must re-run.

- `pockterm/SSH/MLDSA44Ed25519.swift`: the three swift-nio-ssh custom types
  (public key, signature, private key), registered in `SSHAlgorithms.pockterm`.
  Signing follows OpenSSH's `ssh-mldsa-eddsa.c`: M' = "CompositeAlgorithmSignatures2025"
  || label || 0x00 || SHA512(data); ML-DSA signs M' with the label as context,
  Ed25519 signs M'.
- `pockterm/Crypto/PostQuantumKey.swift`: reads and writes the `openssh-key-v1`
  container, including `aes*-ctr` + bcrypt passphrase protection. Seeds must
  reproduce the stored public key or the file is rejected.
- `pockterm/Crypto/BcryptPBKDF.swift`: bcrypt_pbkdf in Swift. Citadel keeps its
  copy private and its reader only knows the types it can sign with, so a
  passphrase-protected post-quantum key has to be unlocked here. Checked against
  a key `ssh-keygen -N` wrote.
- Generated keys are stored as a real, unencrypted `openssh-key-v1` file in the
  Keychain (device-only, while-unlocked), so they export to OpenSSH unchanged.
- Connections: `SSHCredentials.authenticationMethod()` builds a custom
  authentication delegate for this key type, so shell, SFTP and port forwards
  agree.
- The public key line is about 1.8 KB, so the key detail screen offers Copy and
  Share and does not render it in full.
- Host keys: registering the type also lets a server present one as a host key.
  `HostKeyInspector` gives it a fingerprint like any other key.

## Secure Enclave

Not possible, and the app says so, loudly. The Secure Enclave supports neither
ML-DSA-44 nor Ed25519: Apple only offers ML-DSA-65 and ML-DSA-87, and no
Ed25519. The key therefore lives in the Keychain. The text is shown where the
key is made and on its detail screen, localized in every language.

## Out of scope

- Secure Enclave storage (above).
- `ssh-mldsa87-p384`: no released OpenSSH accepts it until 10.7.
- Using this key type as a host key on our side (the client only verifies).
- Certificates (`-cert`) and agent forwarding of this key.

## Tests

`PostQuantumKeyTests`: sign/verify round trip, tampering with either half,
parsing a fixture made by OpenSSH and matching its public key, an SSHSIG
signature produced by `ssh-keygen -Y sign` (known answer), bcrypt-protected
import, truncated files. Three more log in to a live sshd on 127.0.0.1:2298 and
skip when none is there (see the comment above them).
