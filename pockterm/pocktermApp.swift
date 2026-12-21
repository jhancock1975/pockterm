import SwiftUI
import SwiftData

@main
struct pocktermApp: App {
    private let container = AppContainer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView(secretStore: container.secretStore, sessions: container.sessions,
                        forwards: container.forwards)
                .modelContainer(container.modelContainer)
                .background { GlassesSceneAccessory().accessibilityHidden(true) }
                #if targetEnvironment(macCatalyst)
                .background { MacWindowSizer().accessibilityHidden(true) }
                #endif
                .task { AIAvailability.shared.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        container.modelRefresher.refreshStaleCatalogs()
                        container.sessions.checkConnections()
                    }
                }
        }
        #if targetEnvironment(macCatalyst)
        .commands { MacCommands(sessions: container.sessions) }
        #endif
    }
}
