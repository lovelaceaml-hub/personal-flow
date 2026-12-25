import AppCore
import SwiftUI
import UIKit

@main
struct PersonalFlowApp: App {
    @State private var host: SessionHost?

    init() {
        #if DEBUG
        if WebMicSelfTest.isRequested || RecordPagePreview.isRequested { return }
        #endif
        _host = State(initialValue: try? SessionHost.open())
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if WebMicSelfTest.isRequested {
                Color.clear
                    .task { await runRecorderSelfTest() }
                    .onOpenURL(perform: WebMicSelfTest.recordKeyboardRoute)
            } else if RecordPagePreview.isRequested {
                RecordPagePreview()
            } else {
                appContent
            }
            #else
            appContent
            #endif
        }
    }

    @ViewBuilder
    private var appContent: some View {
        if let host {
            PersonalFlowView(host: host)
                .onOpenURL(perform: host.handleIncomingURL)
        } else {
            ContentUnavailableView {
                Label("Personal Flow couldn’t open its data", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text("Check available storage and try again.")
            } actions: {
                Button("Try Again") { host = try? SessionHost.open() }
            }
        }
    }

    #if DEBUG
    private func runRecorderSelfTest() async {
        for _ in 0..<40 {
            if let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
                await WebMicSelfTest.run(in: window)
                return
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }
    #endif
}
