import Foundation
import SwiftData

/// Owns the app-wide SwiftData container and the production secret store.
@MainActor
final class AppContainer {
    /// The one container. The app and the glasses scene delegate both reach
    /// it here: UIKit creates the scene delegate, not SwiftUI, so the App's
    /// state can't be handed to it.
    static let shared = AppContainer()

    let modelContainer: ModelContainer
    let secretStore: SecretStore
    let sessions: SessionManager
    let forwards: ForwardRunner
    let modelRefresher: ModelCatalogRefresher
    let display = ExternalDisplay()
    private let network = NetworkChangeMonitor()

    private init() {
        let container = try! ModelContainer(
            for: Host.self, Identity.self, SSHKeyRecord.self, KnownHostRecord.self,
            HostGroup.self, Snippet.self, PortForward.self, CommandHistory.self,
            AISettings.self, ConnectionSettings.self, AssistantMessageRecord.self)
        let store = KeychainSecretStore()
        modelContainer = container
        secretStore = store
        sessions = SessionManager(secretStore: store, modelContext: container.mainContext)
        forwards = ForwardRunner(secretStore: store, modelContext: container.mainContext)
        modelRefresher = ModelCatalogRefresher(secretStore: store)
        display.onConnectionChange = { [sessions] connected in
            // The glasses' terminal is gone with them: the pointer lets go of
            // it rather than follow it back onto the phone.
            if !connected { GlassesPointer.shared.target = nil }
            sessions.setGlassesMode(connected)
        }
        network.onChange = { [sessions] in sessions.checkConnections() }
        network.start()
    }
}
