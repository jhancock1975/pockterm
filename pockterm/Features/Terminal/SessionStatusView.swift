import SwiftUI

/// What a session shows when it isn't simply connected: connecting, failed,
/// closed, dropped for inactivity, reconnecting, or lost. It sits over the terminal on the phone
/// and on the glasses, and replaces the file browser in glasses mode.
struct SessionStatusView: View {
    let session: TerminalSession
    let manager: SessionManager

    var body: some View {
        switch session.status {
        case .connecting:
            ProgressView("Connecting…").controlSize(.large).tint(.white)
        case .failed(let message):
            ContentUnavailableView("Connection Failed", systemImage: "xmark.octagon",
                                   description: Text(message))
                .foregroundStyle(.white)
        case .closed:
            ContentUnavailableView("Session Closed", systemImage: "bolt.horizontal",
                                   description: Text("The remote shell ended."))
                .foregroundStyle(.white)
        case .idleDisconnected:
            ContentUnavailableView {
                Label("Disconnected due to inactivity", systemImage: "moon.zzz")
            } description: {
                Text("This session was closed after being idle. You can change how long sessions stay connected.")
            } actions: {
                Button("Change how long sessions stay connected") {
                    manager.requestOpenConnectionSettings = true
                    manager.minimize()   // dismiss the full-screen terminal cover
                }
            }
            .foregroundStyle(.white)
        case .reconnecting:
            ProgressView("Reconnecting…").controlSize(.large).tint(.white)
                .foregroundStyle(.white)
        case .connectionLost:
            ContentUnavailableView {
                Label("Connection Lost", systemImage: "wifi.exclamationmark")
            } description: {
                Text("The connection to the server dropped.")
            } actions: {
                Button("Reconnect") { session.beginReconnecting() }
                    .buttonStyle(.borderedProminent)
            }
            .foregroundStyle(.white)
        case .connected:
            if let silent = session.moshSilentSeconds {
                // mosh's own wording, near enough: the session is fine, the
                // network isn't, and typing will catch up once it's back.
                VStack {
                    Label("Last contact \(silent) s ago", systemImage: "wifi.exclamationmark")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.black)
                        .accessibilityIdentifier("mosh-last-contact")
                    Spacer()
                }
                .padding(.top, 8)
                .allowsHitTesting(false)
            }
        }
    }
}
