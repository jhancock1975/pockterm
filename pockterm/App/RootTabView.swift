import SwiftUI
import UIKit

/// Destinations pushed onto the Settings tab's navigation stack, so other
/// parts of the app (e.g. the inactivity-disconnect screen) can deep-link in.
enum SettingsRoute: Hashable {
    case connection
}

/// Top-level tab navigation.
struct RootTabView: View {
    let secretStore: SecretStore
    let sessions: SessionManager
    let forwards: ForwardRunner

    @State private var selectedTab = 0
    @State private var settingsPath = NavigationPath()
    /// This window's identity, for the one-window-owns-the-terminal rule.
    @State private var windowID = UUID()

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Connections", systemImage: "server.rack", value: 0) {
                HostsListView(secretStore: secretStore, sessions: sessions)
            }
            Tab("Snippets", systemImage: "text.badge.plus", value: 1) {
                SnippetsListView()
            }
            Tab("Keychain", systemImage: "key.fill", value: 2) {
                KeysListView(secretStore: secretStore)
            }
            Tab("Forwarding", systemImage: "arrow.left.arrow.right", value: 3) {
                ForwardsListView(runner: forwards)
            }
            Tab("Settings", systemImage: "gearshape", value: 4) {
                SettingsHomeView(secretStore: secretStore, path: $settingsPath)
            }
        }
        // iPad: the top tab bar overflows five tabs behind a chevron in
        // portrait (the navigation bar's buttons share its row), and further in
        // the longer translations. Sidebar-adaptable adds the sidebar button,
        // which lists all five, the way Music and TV do it. Not opened by
        // default: in portrait it slides over and dims the content. iPhone
        // keeps the bottom bar.
        .tabViewStyle(.sidebarAdaptable)
        // The system's mini-player slot: sits above the tab bar rather than
        // covering it, the way Music parks a playing track. Falls back to a
        // bottom safe-area inset on iOS < 26, where the accessory API and its
        // glass background don't exist.
        .minimizedSessionAccessory(sessions: sessions, window: windowID)
        .fullScreenCover(isPresented: presentingSessions, onDismiss: rebuildMacToolbar) {
            SessionTabsView(manager: sessions).macHidesWindowTitle()
        }
        .background {
            WindowKeyProbe { sessions.windowBecameKey(windowID) }
                .accessibilityHidden(true)
        }
        .onDisappear { sessions.windowClosed(windowID) }
        .onChange(of: sessions.requestOpenConnectionSettings) { _, want in
            guard want else { return }
            selectedTab = 4                       // Settings tab
            settingsPath = NavigationPath()
            settingsPath.append(SettingsRoute.connection)
            sessions.requestOpenConnectionSettings = false
        }
    }

    /// A full-screen cover takes the window's toolbar buttons (Add, Search,
    /// Help) with it on the Mac and does not give them back until the tab
    /// changes, so change it for a moment.
    private func rebuildMacToolbar() {
        #if targetEnvironment(macCatalyst)
        let tab = selectedTab
        selectedTab = tab == 0 ? 1 : 0
        DispatchQueue.main.async { selectedTab = tab }
        #endif
    }

    /// Dismissing the cover minimizes rather than disconnecting; sessions stay
    /// connected and are restored from the accessory bar or the Hosts list.
    /// Sessions end only via the explicit close buttons in the tab strip.
    /// The terminal shows in one window only (iPad can have several); when it
    /// moves to another window this one's cover closes without minimizing.
    private var presentingSessions: Binding<Bool> {
        Binding(get: { sessions.presentsTerminal(in: windowID) },
                set: { if !$0, sessions.presentsTerminal(in: windowID) { sessions.minimize() } })
    }
}

/// Reports when the window this view sits in becomes the key window, so the
/// session manager knows which iPad window the user is working in.
private struct WindowKeyProbe: UIViewRepresentable {
    let becameKey: () -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.becameKey = becameKey
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.becameKey = becameKey
    }

    final class ProbeView: UIView {
        var becameKey: (() -> Void)?

        // Selector-based, so the center drops it when the view deallocates.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: UIWindow.didBecomeKeyNotification, object: nil)
            guard let window else { return }
            center.addObserver(self, selector: #selector(windowDidBecomeKey),
                               name: UIWindow.didBecomeKeyNotification, object: window)
            if window.isKeyWindow { becameKey?() }
        }

        @objc private func windowDidBecomeKey() { becameKey?() }
    }
}

/// The minimized terminal, parked above the tab bar. Tap to return to the
/// active session. The accessory supplies its own glass background. In a
/// second iPad window it also stands for a terminal shown in another window,
/// and the tap brings it here.
private struct MinimizedSessionBar: View {
    let manager: SessionManager
    let active: TerminalSession
    let window: UUID

    var body: some View {
        Button { manager.reveal(in: window) } label: {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text(active.title).font(.subheadline.weight(.semibold))
                    if manager.sessions.count > 1 {
                        Text("\(manager.sessions.count) sessions")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.up").font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .accessibilityLabel("Resume session \(active.title)")
    }
}

private extension View {
    /// Parks the minimized-session bar above the tab bar. Uses the iOS 26
    /// `tabViewBottomAccessory` slot (with its own glass background) where
    /// available, and falls back to a bottom safe-area inset on iOS < 26.
    @ViewBuilder
    func minimizedSessionAccessory(sessions: SessionManager, window: UUID) -> some View {
        let shows = sessions.showsResumeBar(in: window)
        if #available(iOS 26.1, *) {
            // Enabled only while the bar has something to show. Always
            // installed, the slot drew an empty glass capsule above the tab bar.
            self.tabViewBottomAccessory(isEnabled: shows) {
                if shows, let active = sessions.active {
                    MinimizedSessionBar(manager: sessions, active: active, window: window)
                }
            }
        } else if #available(iOS 26.0, *) {
            self.tabViewBottomAccessory {
                if shows, let active = sessions.active {
                    MinimizedSessionBar(manager: sessions, active: active, window: window)
                }
            }
        } else {
            self.safeAreaInset(edge: .bottom) {
                if shows, let active = sessions.active {
                    MinimizedSessionBar(manager: sessions, active: active, window: window)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
            }
        }
    }
}

private struct SettingsHomeView: View {
    let secretStore: SecretStore
    @AppStorage(GlassesMouseInput.enabledKey) private var glassesMouse = false
    @Binding var path: NavigationPath

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if AIAvailability.shared.isAvailable {
                    NavigationLink {
                        AISettingsView(secretStore: secretStore)
                    } label: {
                        Label("AI Assistant", systemImage: "sparkles")
                    }
                }
                NavigationLink {
                    KeyBarSettingsView()
                } label: {
                    Label("Key Bar", systemImage: "keyboard")
                }
                NavigationLink {
                    ConnectionSettingsView()
                } label: {
                    Label("Connection", systemImage: "network")
                }
                NavigationLink {
                    PostQuantumAuditView()
                } label: {
                    Label("Post-quantum", systemImage: "lock.shield")
                }
                .accessibilityIdentifier("settings-post-quantum")
                Section {
                    Toggle(isOn: $glassesMouse) {
                        Label("Bluetooth Mouse on Glasses", systemImage: "computermouse")
                    }
                    .accessibilityIdentifier("settings-glasses-mouse")
                } footer: {
                    Text("Off: with glasses connected, the phone is the trackpad and a Bluetooth mouse is ignored. On: the mouse moves the pointer on the glasses, and the phone shows Mouse Mode.")
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsRoute.self) { _ in
                ConnectionSettingsView()
            }
        }
    }
}
