import SwiftUI

/// The small label under the session chip that says how this connection's
/// keys were exchanged. Post-quantum is shown in green; a classical exchange
/// is shown quietly in grey, since it is how most servers connect today.
/// Nothing shows until a key exchange has been recorded.
struct KeyExchangeBadge: View {
    let session: TerminalSession
    @State private var showingInfo = false

    var body: some View {
        switch session.keyExchangeKind {
        case .postQuantum:
            button(text: "Post-quantum", symbol: "lock.shield.fill",
                   tint: Color(red: 0.35, green: 0.85, blue: 0.5), id: "pq-badge")
        case .classical:
            button(text: "Classical", symbol: "lock.shield",
                   tint: .gray, id: "pq-classical-badge")
        case .unknown:
            EmptyView()
        }
    }

    private func button(text: LocalizedStringKey, symbol: String, tint: Color, id: String) -> some View {
        Button { showingInfo = true } label: {
            Label(text, systemImage: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().strokeBorder(tint.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityHint("Shows how this connection's keys were exchanged")
        .sheet(isPresented: $showingInfo) { KeyExchangeInfoSheet(session: session) }
    }
}

/// Explains the negotiated key exchange in plain words: what it is, what it
/// protects, and, for a classical one, why and what to change.
struct KeyExchangeInfoSheet: View {
    let session: TerminalSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                KeyExchangeExplanation(name: session.keyExchange,
                                       kind: session.keyExchangeKind)
            }
            .navigationTitle("Key Exchange")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("pq-info-sheet")
        .presentationDetents([.medium, .large])
    }
}

/// The text shared by the session's info sheet and the host editor.
struct KeyExchangeExplanation: View {
    let name: String?
    let kind: KeyExchangeKind

    var body: some View {
        Section {
            switch kind {
            case .postQuantum:
                Label("Post-quantum key exchange", systemImage: "lock.shield.fill")
                    .foregroundStyle(Color(red: 0.2, green: 0.65, blue: 0.35))
                    .accessibilityIdentifier("pq-info-status")
            case .classical:
                Label("Classical key exchange", systemImage: "lock.shield")
                    .accessibilityIdentifier("pq-info-status")
            case .unknown:
                Label("Not connected yet", systemImage: "questionmark.circle")
                    .accessibilityIdentifier("pq-info-status")
            }
            if let name {
                LabeledContent("Algorithm") { Text(verbatim: name).font(.callout.monospaced()) }
                    .accessibilityIdentifier("pq-info-algorithm")
            }
        } footer: {
            switch kind {
            case .postQuantum:
                Text("The session keys were agreed with post-quantum key exchange (ML-KEM-768 + X25519). It protects the keys against future quantum attacks (\"harvest now, decrypt later\"). The server's host key and signatures are still classical.")
            case .classical:
                Text("This connection did not use post-quantum key exchange. The server needs OpenSSH 9.9 or later for mlkem768x25519-sha256; OpenSSH 10 makes it the default.")
                    + Text(verbatim: " ")
                    + (PostQuantum.osSupportsPostQuantum ? Text(verbatim: "") : Text("Post-quantum key exchange also needs iOS 26 on this device."))
            case .unknown:
                Text("Connect to this host to see how its keys are exchanged.")
            }
        }
    }
}
