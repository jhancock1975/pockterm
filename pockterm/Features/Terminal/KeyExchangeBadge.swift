import SwiftUI

/// The shield in front of the session name that says how this connection's
/// keys were exchanged: filled green for post-quantum, an outlined grey one
/// for classical. Tapping it opens a small pop-up with the details. Nothing
/// shows until a key exchange has been recorded.
struct KeyExchangeBadge: View {
    let session: TerminalSession
    @State private var showingInfo = false

    static let postQuantumTint = Color(red: 0.35, green: 0.85, blue: 0.5)

    var body: some View {
        switch session.keyExchangeKind {
        case .postQuantum:
            button(label: "Post-quantum key exchange", symbol: "lock.shield.fill",
                   tint: Self.postQuantumTint, id: "pq-badge")
        case .classical:
            button(label: "Classical key exchange", symbol: "lock.shield",
                   tint: .gray, id: "pq-classical-badge")
        case .unknown:
            EmptyView()
        }
    }

    private func button(label: LocalizedStringKey, symbol: String, tint: Color, id: String) -> some View {
        Button { showingInfo = true } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .accessibilityHint("Shows how this connection's keys were exchanged")
        .popover(isPresented: $showingInfo, arrowEdge: .top) {
            KeyExchangePopover(name: session.keyExchange, kind: session.keyExchangeKind)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The badge's pop-up: what was negotiated, in a few lines.
struct KeyExchangePopover: View {
    let name: String?
    let kind: KeyExchangeKind

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KeyExchangeExplanation.status(kind)
                .font(.subheadline.weight(.semibold))
            if let name {
                Text(verbatim: name)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("pq-info-algorithm")
            }
            KeyExchangeExplanation.footer(kind)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 290, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pq-info-popover")
    }
}

/// The text shared by the badge's pop-up and the host editor.
struct KeyExchangeExplanation: View {
    let name: String?
    let kind: KeyExchangeKind

    var body: some View {
        Section {
            Self.status(kind)
            if let name {
                LabeledContent("Algorithm") { Text(verbatim: name).font(.callout.monospaced()) }
                    .accessibilityIdentifier("pq-info-algorithm")
            }
        } footer: {
            Self.footer(kind)
        }
    }

    @ViewBuilder
    static func status(_ kind: KeyExchangeKind) -> some View {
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
    }

    static func footer(_ kind: KeyExchangeKind) -> Text {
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
