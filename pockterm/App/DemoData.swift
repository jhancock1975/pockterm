#if DEBUG
import Foundation
import SwiftData

/// Made-up hosts and keys for store screenshots, in memory only, so a capture
/// never shows or touches what the app has stored on this machine. Debug
/// builds only: launch with `-demoData YES`.
///
/// With DEMO_KEY (a private key), DEMO_USER, DEMO_PORT and DEMO_HOSTKEY (the
/// server's public key, base64) in the environment, the "aurora" host logs in
/// to that server on this machine. Without them it is only for show.
enum DemoData {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "demoData") }

    @MainActor static func fill(_ ctx: ModelContext, _ secrets: SecretStore) {
        let env = ProcessInfo.processInfo.environment
        let live = env["DEMO_KEY"] != nil

        func key(_ label: String, _ made: GeneratedKey) -> SSHKeyRecord {
            let record = SSHKeyRecord(label: label, keyType: made.keyType,
                                      publicKeyOpenSSH: made.publicKeyOpenSSH)
            try? secrets.setString(made.privateKeyPEM, for: record.id.uuidString)
            ctx.insert(record)
            return record
        }
        var keys: [SSHKeyRecord] = []
        if let made = try? KeyManager.generatePostQuantum(comment: "macbook@pockterm") {
            keys.append(key("MacBook", made))
        }
        keys.append(key("Homelab", KeyManager.generateEd25519(comment: "homelab@pockterm")))
        if let made = try? KeyManager.generatePostQuantum(comment: "production@pockterm") {
            _ = key("Production", made)
        }

        let deploy = Identity(label: "deploy", username: "deploy", authMethod: .key, keyRef: keys[0].id)
        let admin = Identity(label: "admin", username: "admin", authMethod: .key, keyRef: keys[keys.count - 1].id)
        ctx.insert(deploy)
        ctx.insert(admin)

        let production = HostGroup(name: "Aurora")
        let home = HostGroup(name: "Homelab")
        ctx.insert(production)
        ctx.insert(home)

        let aurora = Host(label: "aurora", address: "aurora.example.com", identity: deploy,
                          group: production, lastConnectedAt: .now)
        if live, let pem = env["DEMO_KEY"] {
            let login = Identity(label: "demo", username: env["DEMO_USER"] ?? "", authMethod: .key, keyRef: UUID())
            try? secrets.setString(pem, for: login.keyRef!.uuidString)
            ctx.insert(login)
            aurora.address = "127.0.0.1"
            aurora.port = Int(env["DEMO_PORT"] ?? "") ?? 22
            aurora.identity = login
            if let blob = env["DEMO_HOSTKEY"].flatMap({ Data(base64Encoded: $0) }) {
                ctx.insert(KnownHostRecord(hostAddress: aurora.address, port: aurora.port,
                                           keyType: "ssh-ed25519",
                                           fingerprintSHA256: KnownHostsStore.fingerprintSHA256(ofHostKey: blob)))
            }
        }
        ctx.insert(aurora)
        ctx.insert(Host(label: "aurora-db", address: "db.aurora.example.com", identity: deploy, group: production))
        ctx.insert(Host(label: "aurora-staging", address: "staging.example.com", port: 2222,
                        identity: deploy, group: production))
        ctx.insert(Host(label: "nas", address: "192.168.1.20", identity: admin, group: home,
                        lastConnectedAt: .now.addingTimeInterval(-3600), hostProtocol: .sftp))
        ctx.insert(Host(label: "raspberrypi", address: "192.168.1.42", identity: admin, group: home, useMosh: true))
        try? ctx.save()
    }
}
#endif
