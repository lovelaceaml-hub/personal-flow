#if os(iOS)
import PersonalFlowContracts
import SwiftUI

struct FamilyLinkPanel: View {
    @Bindable var host: SessionHost
    @State private var scanning = false
    @State private var busy = false
    @State private var notice: String?
    @State private var disconnecting = false

    var body: some View {
        Section {
            if let family = host.config.family {
                Label("Family dictation paired", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Check connection") {
                    busy = true
                    notice = nil
                    Task {
                        defer { busy = false }
                        do {
                            try await family.check()
                            notice = "Connected. Tap the keyboard microphone to dictate."
                        } catch {
                            notice = "Wake the Mac and join the same Wi-Fi. Allow Local Network in Settings."
                        }
                    }
                }
                Button("Disconnect this phone", role: .destructive) { disconnecting = true }
                    .confirmationDialog("Disconnect family dictation?", isPresented: $disconnecting) {
                        Button("Disconnect", role: .destructive) {
                            host.saveConfig(CloudConfig())
                            notice = host.config.family == nil ? "Disconnected. Your notes are still here." : "Unable to disconnect."
                        }
                    }
            } else {
                Button { notice = nil; scanning = true } label: {
                    Label("Scan family code", systemImage: "qrcode.viewfinder")
                }
            }
            if busy { ProgressView("Connecting…") }
            if let notice { Text(notice).font(.callout) }
        } header: {
            Text("Family dictation")
        } footer: {
            Text("Your recordings and text go through the family Mac to its speech and writing services. Notes and keyboard learning stay on this phone. Typing works offline.")
        }
        .disabled(busy)
        .sheet(isPresented: $scanning) {
            QRScannerView(onScanned: { code in
                scanning = false
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let next = try await FamilyConnection.pair(code)
                        host.saveConfig(next)
                        notice = host.config.family != nil
                            ? "Paired. Enable Personal Flow in Settings › General › Keyboard › Keyboards. Allow Full Access for dictation."
                            : "Could not save the connection. Generate a new code and try again."
                    } catch FamilyConnection.PairError.invalid {
                        notice = "Scan the code from Family Setup. The regular Mac setup code cannot be used here."
                    } catch FamilyConnection.PairError.failed {
                        notice = "The code expired or was used. Open Family Setup for a new code."
                    } catch {
                        notice = "Join the Mac’s Wi-Fi and allow Local Network access, then scan again."
                    }
                }
            }, onCancel: { scanning = false })
        }
    }
}
#endif
