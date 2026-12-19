import SwiftUI
import SwiftData

/// What a saved host's recorded key exchange says about it.
nonisolated enum PostQuantumAudit {
    static func statusText(for keyExchange: String?) -> String {
        switch PostQuantum.classify(keyExchange) {
        case .postQuantum: String(localized: "Post-quantum")
        case .classical: String(localized: "Classical")
        case .unknown: String(localized: "Not connected yet")
        }
    }

    /// Hosts in the order the audit shows them: post-quantum, then classical,
    /// then those never connected, each group by label.
    static func sorted(_ hosts: [Host]) -> [Host] {
        func rank(_ host: Host) -> Int {
            switch PostQuantum.classify(host.lastKeyExchange) {
            case .postQuantum: 0
            case .classical: 1
            case .unknown: 2
            }
        }
        return hosts.sorted { (rank($0), $0.label) < (rank($1), $1.label) }
    }
}

/// Settings > Post-quantum: the key exchange each saved host last negotiated.
struct PostQuantumAuditView: View {
    @Query(sort: \Host.label) private var hosts: [Host]

    var body: some View {
        List {
            Section {
                if hosts.isEmpty {
                    Text("No hosts yet.").foregroundStyle(.secondary)
                }
                ForEach(PostQuantumAudit.sorted(hosts)) { host in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(host.label)
                            if let name = host.lastKeyExchange {
                                Text(verbatim: name).font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        let kind = PostQuantum.classify(host.lastKeyExchange)
                        Label(PostQuantumAudit.statusText(for: host.lastKeyExchange),
                              systemImage: kind == .postQuantum ? "lock.shield.fill" : "lock.shield")
                            .font(.footnote)
                            .foregroundStyle(kind == .postQuantum ? Color.green : Color.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("pq-audit-\(host.label)")
                }
            } footer: {
                Text("Shows the key exchange each host used the last time you connected. Post-quantum key exchange (ML-KEM-768 + X25519) protects session keys against future quantum attacks (\"harvest now, decrypt later\"). Host keys and signatures are still classical. A host shows Classical when its server is older than OpenSSH 9.9, or when this device runs an iOS earlier than 26.")
            }
        }
        .navigationTitle("Post-quantum")
        .navigationBarTitleDisplayMode(.inline)
    }
}
