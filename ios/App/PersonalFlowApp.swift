import AppCore
import SwiftUI

/// Thin shell only. All logic lives in the local `AppCore` package so that adding or
/// changing behaviour never requires touching the frozen `PersonalFlow.xcodeproj`.
@main
struct PersonalFlowApp: App {
    @State private var host: SessionHost

    init() {
        DeviceSmoke.runIfRequested()
        _host = State(initialValue: SessionHost())
    }

    var body: some Scene {
        WindowGroup {
            PersonalFlowView(host: host)
        }
    }
}
