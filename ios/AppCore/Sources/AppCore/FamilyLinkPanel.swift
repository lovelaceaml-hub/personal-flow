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
                Label(family.isCloud ? "Dictation anywhere" : "Home Wi-Fi dictation", systemImage: "checkmark.circle.fill")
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
                            notice = family.isCloud ? "Check cellular data or Wi-Fi. If access was reset, scan a fresh code." : "Wake the Mac and join the same Wi-Fi."
                        }
                    }
                }
                Button("Disconnect this phone", role: .destructive) { disconnecting = true }
                    .confirmationDialog("Disconnect family dictation?", isPresented: $disconnecting) {
                        Button("Disconnect", role: .destructive) {
                            var next = CloudConfig()
                            next.offlineReady = host.config.offlineReady
                            host.saveConfig(next)
                            notice = host.config.family == nil ? "Disconnected. Your notes are still here." : "Unable to disconnect."
                        }
                    }
            }
            if host.config.family?.isCloud != true {
                Button { notice = nil; scanning = true } label: {
                    Label("Scan family code", systemImage: "qrcode.viewfinder")
                }
            }
            if host.config.offlineReady == true {
                Label("English offline backup enabled", systemImage: "iphone")
            } else {
                Button("Enable offline English dictation") {
                    busy = true
                    notice = nil
                    Task {
                        defer { busy = false }
                        do {
                            try await FamilyOffline.prepare()
                            var next = host.config
                            next.offlineReady = true
                            host.saveConfig(next)
                            notice = host.config.offlineReady == true ? "Ready for dictation without a connection." : "Could not save the setting."
                        } catch {
                            notice = "Offline speech requires a supported iPhone and an English model. Try again on Wi-Fi."
                        }
                    }
                }
            }
            if busy { ProgressView("Setting up…") }
            if let notice { Text(notice).font(.callout) }
        } header: {
            Text("Family dictation")
        } footer: {
            Text(host.config.family?.isCloud == false
                 ? "Home mode needs the Mac. Scan the cloud code to switch to cellular and Wi-Fi."
                 : "Cloud dictation sends audio and text through Cloudflare to the family speech and writing services. Offline backup uses Apple speech on this phone. Notes and keyboard learning stay separate.")
        }
        .disabled(busy)
        .sheet(isPresented: $scanning) {
            QRScannerView(onScanned: { code in
                scanning = false
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        var next = try await FamilyConnection.pair(code)
                        next.offlineReady = host.config.offlineReady
                        host.saveConfig(next)
                        notice = host.config.family != nil
                            ? "Paired. Enable Personal Flow in Settings › General › Keyboard › Keyboards. Allow Full Access for dictation."
                            : "Could not save the connection. Generate a new code and try again."
                    } catch FamilyConnection.PairError.invalid {
                        notice = "Scan the code from Family Setup. The regular Mac setup code cannot be used here."
                    } catch FamilyConnection.PairError.failed {
                        notice = "The code expired or was used. Open Family Setup for a new code."
                    } catch {
                        notice = "Check your connection and scan a fresh family code."
                    }
                }
            }, onCancel: { scanning = false })
        }
    }
}
#endif
