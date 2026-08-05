import AppCore
import SwiftUI

/// Thin shell only. All logic lives in the local `AppCore` package so that adding or
/// changing behaviour never requires touching the frozen `PersonalFlow.xcodeproj`.
@main
struct PersonalFlowApp: App {
    @StateObject private var host = SessionHost()

    var body: some Scene {
        WindowGroup {
            SessionView(host: host)
                .task { await host.requestMicrophoneAccess() }
        }
    }
}
