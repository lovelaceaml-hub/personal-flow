import AppCore
import SwiftUI
import UIKit

@main
struct PersonalFlowApp: App {
    @State private var host = try? SessionHost.open()

    var body: some Scene {
        WindowGroup {
            if let host {
                PersonalFlowView(host: host)
                    .onOpenURL(perform: host.handleIncomingURL)
                    #if DEBUG
                    .task {
                        if WebMicSelfTest.isRequested,
                           let window = UIApplication.shared.connectedScenes
                               .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
                            await WebMicSelfTest.run(in: window)
                        }
                    }
                    #endif
            } else {
                ContentUnavailableView {
                    Label("Personal Flow couldn’t open its data", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Check available storage and try again.")
                } actions: {
                    Button("Try Again") {
                        host = try? SessionHost.open()
                    }
                }
            }
        }
    }
}
