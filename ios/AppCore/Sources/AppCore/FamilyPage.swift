#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// The connection of a family phone, in place of provider keys and sync.
struct FamilyPage: View {
    let host: SessionHost
    @Binding var problem: String?
    let scan: () -> Void
    @State private var status: FamilyConnection.Status?
    @State private var isChecking = false
    @State private var isDownloading = false
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                if let family = host.config.family {
                    LabeledContent("Dictation", value: words)
                    Button(isChecking ? "Checking…" : "Check Connection") {
                        isChecking = true
                        Task {
                            status = await family.check()
                            isChecking = false
                        }
                    }
                    .disabled(isChecking)
                }
                Button(host.config.family == nil ? "Scan Code" : "Scan a New Code", action: scan)
            } footer: {
                Text("The Mac shows the code in Personal Flow, under Settings, Devices. Sound and text go through the family’s own service to the speech and writing services. It keeps neither. Your history, words, styles and settings stay on this iPhone.")
            }
            Section {
                if host.config.offlineReady {
                    LabeledContent("English without a connection", value: "Ready")
                } else {
                    Button(isDownloading ? "Downloading…" : "Download English for Offline Use", action: download).disabled(isDownloading)
                }
            } footer: {
                Text("When no service can be reached, this iPhone writes down the words itself, without cleanup.")
            }
            if host.config.family != nil {
                Button("Disconnect", role: .destructive) { confirming = true }
                    .confirmationDialog("Disconnect this iPhone?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Disconnect", role: .destructive) {
                            status = nil
                            problem = host.updateConfig { $0.use(family: nil) }
                        }
                    } message: {
                        Text("Your history, words and settings stay. Dictation needs a new code.")
                    }
            }
        }
        .onChange(of: host.config.family) { status = nil }
    }

    private var words: String {
        switch status {
        case .ended: "Access ended"
        case .unreachable: "Can’t be reached"
        case .working: "Working"
        case nil: "Connected"
        }
    }

    private func download() {
        isDownloading = true
        Task {
            defer { isDownloading = false }
            do {
                try await OfflineEnglish.prepare()
                problem = host.updateConfig { $0.offlineReady = true }
            } catch {
                problem = "English could not be downloaded. Try again on Wi-Fi."
            }
        }
    }
}
#endif
