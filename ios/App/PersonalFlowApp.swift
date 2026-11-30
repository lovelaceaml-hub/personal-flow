import AppCore
import SwiftUI

@main
struct PersonalFlowApp: App {
    @State private var host = SessionHost()

    var body: some Scene {
        WindowGroup {
            PersonalFlowView(host: host)
                .onOpenURL { url in
                    host.handleIncomingURL(url)
                }
        }
    }
}
