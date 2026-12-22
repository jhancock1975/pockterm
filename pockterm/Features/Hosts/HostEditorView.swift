import SwiftUI
import SwiftData

struct HostEditorView: View {
    /// Which text field holds focus, so the keyboard accessory can drop it.
    private enum Field: Hashable {
        case label, address, port
    }

    let secretStore: SecretStore
    @Bindable var host: Host
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Identity.label) private var identities: [Identity]
    @Query(sort: \HostGroup.name) private var groups: [HostGroup]
    @FocusState private var focusedField: Field?

    /// Empty is fine (mosh's own range); anything else has to parse.
    private var moshPortsValid: Bool {
        !host.useMosh || host.moshPorts.trimmingCharacters(in: .whitespaces).isEmpty
            || MoshBootstrap.portRange(host.moshPorts) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Protocol", selection: $host.hostProtocol) {
                        ForEach(HostProtocol.allCases) { proto in
                            Label(proto.title, systemImage: proto.symbol).tag(proto)
                        }
                    }
                } footer: {
                    Text("SFTP runs over the same SSH connection, so the settings below apply either way. This only picks what opens when you tap the host — long-press a host to reach the other.")
                }
                Section("Connection") {
                    TextField("Label", text: $host.label)
                        .technicalField()
                        .focused($focusedField, equals: .label)
                    TextField("Address", text: $host.address)
                        .technicalField()
                        .keyboardType(.URL)
                        .focused($focusedField, equals: .address)
                    TextField("Port", value: $host.port, format: .technicalPort)
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .port)
                    Picker("Keep-alive", selection: $host.keepAliveSeconds) {
                        Text("Default (inherit)").tag(0)
                        ForEach(KeepAlive.options.filter { $0.seconds != 0 }) { opt in
                            Text(opt.label).tag(opt.seconds)
                        }
                    }
                }
                Section {
                    Picker("Reconnect Automatically", selection: $host.autoReconnect) {
                        Text("Default (inherit)").tag(Bool?.none)
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    }
                    Picker("Reopen in tmux", selection: $host.tmuxAttach) {
                        Text("Default (inherit)").tag(Bool?.none)
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    }
                } header: {
                    Text("Reconnect")
                } footer: {
                    Text("Reopen in tmux starts every session inside the tmux session \"pockterm\", so a reconnect lands you back where you were.")
                }
                Section {
                    Toggle("Use Mosh", isOn: $host.useMosh)
                    if host.useMosh {
                        Picker("Quit When Idle For", selection: $host.moshIdleHours) {
                            Text("24 hours").tag(24)
                            Text("48 hours").tag(48)
                            Text("96 hours").tag(96)
                            Text("1 week").tag(168)
                            Text("Never").tag(0)
                        }
                        TextField("UDP Ports", text: $host.moshPorts,
                                  prompt: Text(verbatim: "60000:61000"))
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Mosh")
                } footer: {
                    if host.useMosh && !moshPortsValid {
                        Text("UDP Ports takes one port, such as 60001, or a range, such as 60001:60010.")
                            .foregroundStyle(.red)
                    } else if host.useMosh {
                        Text("Keeps the terminal alive when your phone changes networks or sleeps. Pockterm signs in over SSH, then switches to mosh. The host needs mosh installed and UDP ports 60000–61000 open.") + Text(verbatim: " ") + Text("If the server hears nothing from this phone for that long, it ends the session, so one left behind when iOS closes Pockterm doesn't run forever.") + Text(verbatim: " ") + Text("If the host's firewall opens only some UDP ports, put them in UDP Ports.")
                    } else {
                        Text("Keeps the terminal alive when your phone changes networks or sleeps. Pockterm signs in over SSH, then switches to mosh. The host needs mosh installed and UDP ports 60000–61000 open.")
                    }
                }
                Section {
                    Toggle("Require Post-quantum", isOn: $host.requirePostQuantum)
                        .disabled(!PostQuantum.osSupportsPostQuantum)
                        .accessibilityIdentifier("host-require-pq")
                    LabeledContent("Last Key Exchange") {
                        Text(PostQuantumAudit.statusText(for: host.lastKeyExchange))
                    }
                    .accessibilityIdentifier("host-last-kex")
                } header: {
                    Text("Post-quantum")
                } footer: {
                    if !PostQuantum.osSupportsPostQuantum {
                        Text("Post-quantum key exchange needs iOS 26 or later. On this device every connection uses classical key exchange.")
                    } else {
                        Text("Off: Pockterm offers post-quantum key exchange first and falls back to classical for servers that lack it. On: it offers only post-quantum (ML-KEM-768 + X25519) and refuses a server that can't do it. That needs OpenSSH 9.9 or later on the server.")
                    }
                }
                Section {
                    Picker("Credentials", selection: $host.identity) {
                        Text("None").tag(Identity?.none)
                        ForEach(identities) { id in
                            Text(id.label).tag(Identity?.some(id))
                        }
                    }
                    NavigationLink("New Credentials") {
                        IdentityEditorView(secretStore: secretStore)
                    }
                } header: {
                    Text("Credentials")
                } footer: {
                    // Say why Save is disabled, rather than leaving the user to
                    // guess at a greyed-out button.
                    if effectiveIdentity == nil {
                        Text("Required — Pockterm needs a username and either a password or a key to sign in.")
                    } else if host.identity == nil {
                        Text("Inherited from this host's group.")
                    }
                }
                Section("Organization") {
                    Picker("Group", selection: $host.group) {
                        Text("None").tag(HostGroup?.none)
                        ForEach(groups) { group in
                            Text(group.name).tag(HostGroup?.some(group))
                        }
                    }
                    Toggle("Favorite", isOn: $host.isFavorite)
                }
                Section("Appearance") {
                    Picker("Theme", selection: $host.themeID) {
                        Text("Default (inherit)").tag(String?.none)
                        ForEach(TerminalTheme.all) { theme in
                            Text(theme.name).tag(String?.some(theme.id))
                        }
                    }
                    Picker("Font", selection: $host.fontID) {
                        Text("Default (inherit)").tag(String?.none)
                        ForEach(TerminalFont.available()) { font in
                            Text(font.name).tag(String?.some(font.id))
                        }
                    }
                    Stepper(host.fontSize == 0 ? "Size: Default"
                                               : "Size: \(host.fontSize)pt",
                            value: $host.fontSize,
                            in: 0...TerminalZoom.maxSize)
                    ThemePreviewRow(themeID: host.themeID ?? "default",
                                    fontID: host.fontID ?? "system")
                }
            }
            #if targetEnvironment(macCatalyst)
            .onKeyPress(.tab, phases: .down) { press in
                // Catalyst doesn't walk SwiftUI text fields with Tab.
                let order: [Field] = [.label, .address, .port]
                guard let current = focusedField, let at = order.firstIndex(of: current) else { return .ignored }
                let step = press.modifiers.contains(.shift) ? -1 : 1
                focusedField = order[(at + step + order.count) % order.count]
                return .handled
            }
            #endif
            .navigationTitle(host.label.isEmpty ? String(localized: "New Host") : host.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(host.address.isEmpty || host.label.isEmpty
                                  || effectiveIdentity == nil || !moshPortsValid)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                // Port uses a number pad, which has no return key — without
                // this the keyboard cannot be dismissed at all.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { focusedField = nil } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel("Dismiss Keyboard")
                }
            }
        }
    }

    /// Credentials actually in force, which a host may inherit from its group
    /// rather than set directly — so validation must not demand a local pick.
    private var effectiveIdentity: Identity? {
        EffectiveHostSettings.resolve(host: host).identity
    }

    private func save() {
        if host.modelContext == nil { ctx.insert(host) }
        if host.fontSize != 0 && host.fontSize < TerminalZoom.minSize {
            host.fontSize = TerminalZoom.minSize
        }
        try? ctx.save()
        dismiss()
    }
}
