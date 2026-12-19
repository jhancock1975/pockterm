import Foundation
import SwiftData

/// What a host opens by default. Both run over the same SSH connection — this
/// only decides whether tapping the host lands you in a terminal or in the
/// file browser. Any host can still reach the other one on demand.
enum HostProtocol: String, CaseIterable, Identifiable {
    case ssh
    case sftp

    var id: String { rawValue }

    /// Shown in the protocol picker and spoken by VoiceOver on the host row,
    /// so it is localized. The protocol names themselves stay verbatim.
    var title: String {
        switch self {
        case .ssh: String(localized: "SSH (Terminal)")
        case .sftp: String(localized: "SFTP (Files)")
        }
    }

    var symbol: String {
        switch self {
        case .ssh: "terminal"
        case .sftp: "folder"
        }
    }
}

@Model final class Host {
    var id: UUID
    var label: String
    var address: String
    var port: Int
    var identity: Identity?
    var startupSnippet: String?
    var group: HostGroup?
    var isFavorite: Bool
    var lastConnectedAt: Date?
    var themeID: String?
    var fontID: String?
    // Inline default required: SwiftData lightweight migration crashes existing stores without it. 0 = inherit sentinel.
    var fontSize: Int = 0
    // Inline default required: SwiftData lightweight migration crashes existing stores without it. 0 = inherit sentinel.
    var keepAliveSeconds: Int = 0
    // Inline default required: SwiftData lightweight migration crashes existing stores without it.
    // Stored raw so an unknown future value degrades to .ssh instead of failing to load.
    var protocolRaw: String = HostProtocol.ssh.rawValue
    /// Reconnect on its own when the connection drops. nil = inherit.
    var autoReconnect: Bool?
    /// Open every shell inside the tmux session `pockterm`. nil = inherit.
    var tmuxAttach: Bool?
    /// Run the terminal over mosh (UDP) after signing in over SSH, so it
    /// survives network changes and sleep.
    // Inline default required: SwiftData lightweight migration crashes existing stores without it.
    var useMosh: Bool = false
    /// Hours without contact before mosh-server quits on the host, so a
    /// session iOS killed in the background doesn't run there forever. 0 = never.
    // Literal inline default, for the same migration reason as useMosh.
    var moshIdleHours: Int = 96
    /// UDP ports mosh-server may listen on, for a firewall that opens only
    /// some: "60001" or "60001:60010". Empty = mosh's own 60000–61000.
    // Literal inline default, for the same migration reason as useMosh.
    var moshPorts: String = ""

    /// Offer only the post-quantum key exchange, and refuse a server that
    /// cannot do it. Off by default.
    // Literal inline default, for the same migration reason as useMosh.
    var requirePostQuantum: Bool = false
    /// The key exchange the last connection to this host negotiated, such as
    /// `mlkem768x25519-sha256`. nil until the host has been connected to.
    var lastKeyExchange: String?

    var hostProtocol: HostProtocol {
        get { HostProtocol(rawValue: protocolRaw) ?? .ssh }
        set { protocolRaw = newValue.rawValue }
    }

    init(id: UUID = UUID(), label: String, address: String, port: Int = 22,
         identity: Identity? = nil, startupSnippet: String? = nil,
         group: HostGroup? = nil, isFavorite: Bool = false, lastConnectedAt: Date? = nil,
         themeID: String? = nil, fontID: String? = nil, fontSize: Int = 0,
         keepAliveSeconds: Int = 0, hostProtocol: HostProtocol = .ssh,
         autoReconnect: Bool? = nil, tmuxAttach: Bool? = nil, useMosh: Bool = false) {
        self.id = id
        self.label = label
        self.address = address
        self.port = port
        self.identity = identity
        self.startupSnippet = startupSnippet
        self.group = group
        self.isFavorite = isFavorite
        self.lastConnectedAt = lastConnectedAt
        self.themeID = themeID
        self.fontID = fontID
        self.fontSize = fontSize
        self.keepAliveSeconds = keepAliveSeconds
        self.protocolRaw = hostProtocol.rawValue
        self.autoReconnect = autoReconnect
        self.tmuxAttach = tmuxAttach
        self.useMosh = useMosh
    }
}
