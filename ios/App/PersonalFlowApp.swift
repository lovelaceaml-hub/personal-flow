import AppCore
import SwiftUI
import UIKit

@main
struct PersonalFlowApp: App {
    @State private var host = SessionHost()

    var body: some Scene {
        WindowGroup {
            PersonalFlowView(host: host)
                .onOpenURL { url in
                    host.handleIncomingURL(url)
                }
                #if DEBUG
                .task {
                    if WebMicSelfTest.isRequested,
                       let window = UIApplication.shared.connectedScenes
                           .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
                        await WebMicSelfTest.run(in: window)
                    }
                }
                #endif
        }
    }
}
