#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// The container app's whole interface.
///
/// It has one job that matters — arm a session so the keyboard can dictate — and it is
/// built so that job is the first and largest thing on the screen. Everything else is
/// setup, and setup is only shown while it is still unfinished. The 0B evidence screen this
/// replaces is preserved in git history and its findings in `spikes/phase0b-evidence/`.
public struct PersonalFlowView: View {
    @State private var host: SessionHost
    @State private var pairingCode = ""
    @State private var pairingError: String?
    @State private var pairing = false
    @State private var endpointText = ""
    @State private var editingEndpoint = false
    @State private var downloadProgress: Double?
    @State private var copied = false

    public init(host: SessionHost) {
        _host = State(initialValue: host)
    }

    public var body: some View {
        NavigationStack {
            Group {
                if host.credentials.isPaired {
                    mainScreen
                } else {
                    pairingScreen
                }
            }
            .navigationTitle("Personal Flow")
            .toolbar {
                if host.credentials.isPaired {
                    NavigationLink {
                        settingsScreen
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
        .task {
            if host.microphone == .undetermined { await host.requestMicrophone() }
            await host.refreshOfflineAvailability()
        }
    }

    // MARK: - Pairing

    private var pairingScreen: some View {
        Form {
            Section {
                Text("Personal Flow dictates on this iPhone using your own Mac. "
                     + "Nothing you say goes to any company.")
                .font(.callout)
            }

            Section("Pair with the Mac") {
                Text("On the Mac, open Personal Flow's settings, go to **Phone**, and press "
                     + "**Show pairing code**. Type those six digits here.")
                .font(.footnote)
                .foregroundStyle(.secondary)

                TextField("000000", text: $pairingCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .onChange(of: pairingCode) { _, new in
                        // Digits only, six of them. Typing a seventh should do nothing
                        // rather than silently ruin a code he entered correctly.
                        let digits = new.filter(\.isNumber)
                        pairingCode = String(digits.prefix(6))
                    }

                if let pairingError {
                    Text(pairingError).font(.footnote).foregroundStyle(.red)
                }

                Button(pairing ? "Pairing…" : "Pair this iPhone") { pair() }
                    .disabled(pairingCode.count != 6 || pairing)
            }

            Section("The Mac's address") {
                Text(host.credentials.endpoint.displayText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                Button("Change address") {
                    endpointText = host.credentials.endpoint.displayText
                    editingEndpoint = true
                }
            }
        }
        .alert("The Mac's address", isPresented: $editingEndpoint) {
            TextField("https://…", text: $endpointText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let endpoint = DaemonEndpoint(text: endpointText) {
                    host.setEndpoint(endpoint)
                    pairingError = nil
                } else {
                    pairingError = "That is not an https address."
                }
            }
        } message: {
            Text("This is the Tailscale address the Mac serves Personal Flow on. It must start with https.")
        }
    }

    private func pair() {
        pairing = true
        pairingError = nil
        Task {
            switch await host.pair(code: pairingCode) {
            case .success:
                pairingCode = ""
            case .failure(let error):
                pairingError = error.message
            }
            pairing = false
        }
    }

    // MARK: - Main

    private var mainScreen: some View {
        Form {
            sessionSection
            dictateSection
            if let last = host.lastDictation { resultSection(last) }
            if host.pendingCount > 0 { pendingSection }
            if !setupComplete { setupSection }
        }
    }

    private var sessionSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: host.isSessionLive ? "waveform.circle.fill" : "moon.zzz.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(host.isSessionLive ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.isSessionLive ? "Keyboard ready" : "Session ended")
                        .font(.headline)
                    Text(sessionDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            if host.isSessionLive {
                Button("End session", role: .destructive) { host.endSession(reason: "you ended it") }
            } else {
                Button("Start a session") { host.startSession() }
                    .fontWeight(.semibold)
            }

            if let error = host.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } footer: {
            // The single most important sentence in the app: it explains why he has to come
            // back here, so a dead session reads as a rule of iOS rather than a bug.
            Text("iOS only lets an app start listening while it is open. Once a session is "
                 + "running the keyboard can dictate from any app, even with the screen off.")
        }
    }

    private var sessionDetail: String {
        if host.isSessionLive {
            guard let expiry = host.sessionExpiresAt else { return "Dictate from any app." }
            let minutes = max(0, Int(expiry.timeIntervalSinceNow / 60))
            return "Dictate from any app · ends in \(minutes) min unless used"
        }
        switch host.state {
        case .interrupted: return "A call or Siri took the microphone."
        case .expired: return "Tap Start to let the keyboard dictate again."
        default: return "Tap Start to let the keyboard dictate again."
        }
    }

    private var dictateSection: some View {
        Section("Dictate here") {
            VStack(spacing: 10) {
                Button {
                    switch host.activity {
                    case .recording: host.stopDictationFromApp()
                    case .idle: host.startDictationFromApp()
                    default: break
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(recordTint.opacity(0.18))
                            .frame(width: 96, height: 96)
                            .scaleEffect(1 + CGFloat(host.inputLevel) * 0.35)
                            .animation(.easeOut(duration: 0.15), value: host.inputLevel)
                        Image(systemName: recordSymbol)
                            .font(.system(size: 38))
                            .foregroundStyle(recordTint)
                    }
                }
                .buttonStyle(.plain)
                .disabled(host.microphone != .granted)

                Text(activityText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private var recordSymbol: String {
        switch host.activity {
        case .recording: return "stop.fill"
        case .uploading, .transcribingOnDevice: return "ellipsis"
        case .idle: return "mic.fill"
        }
    }

    private var recordTint: Color {
        switch host.activity {
        case .recording: return .red
        case .uploading, .transcribingOnDevice: return .orange
        case .idle: return host.microphone == .granted ? .accentColor : .secondary
        }
    }

    private var activityText: String {
        switch host.activity {
        case .recording: return String(format: "Listening… %.1fs", host.recordedSeconds)
        case .uploading: return "Sending to the Mac…"
        case .transcribingOnDevice: return "Mac unreachable — writing it out on this iPhone"
        case .idle:
            switch host.reachability {
            case .reachable: return "Tap to dictate"
            case .unreachable: return "Tap to dictate · the Mac is not reachable right now"
            case .unauthorized: return "This iPhone is no longer paired — pair it again in Settings"
            case .notPaired: return "Not paired"
            }
        }
    }

    private func resultSection(_ last: SessionHost.Delivered) -> some View {
        Section("Last dictation") {
            Text(last.text).font(.body).textSelection(.enabled)
            if last.offline {
                Label("Written on this iPhone — the Mac will clean it up when it can",
                      systemImage: "iphone.gen3")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !last.isPolished {
                Label("Sent through as-is — the cleanup didn't finish in time",
                      systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = last.text
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
        }
    }

    private var pendingSection: some View {
        Section("Waiting for the Mac") {
            Label(
                "\(host.pendingCount) recording\(host.pendingCount == 1 ? "" : "s") saved on this iPhone",
                systemImage: "tray.full"
            )
            .font(.callout)
            if host.stuckCount > 0 {
                // Saying "they will be sent as soon as the Mac is reachable" while some of
                // them never can be would be a comfortable lie. Name the ones that are
                // stuck instead. (Found by the Phase 3 review.)
                Label(
                    "\(host.stuckCount) of them the Mac keeps refusing — those will not be sent",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                Text("They stay on this iPhone for two weeks in case they are needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if host.pendingCount > host.stuckCount {
                Text("The rest will be sent as soon as the Mac is reachable.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("Try again now") { host.retryPending() }
        }
    }

    // MARK: - Setup

    private var setupComplete: Bool {
        host.microphone == .granted && host.appGroup.isUsable
    }

    private var setupSection: some View {
        Section("Finish setting up") {
            if host.microphone != .granted {
                setupRow(
                    title: "Allow the microphone",
                    detail: "Personal Flow cannot hear you without it.",
                    action: "Open Settings"
                ) { openSettings() }
            }
            if !host.appGroup.isUsable {
                Label {
                    VStack(alignment: .leading) {
                        Text("Shared storage is unavailable")
                        Text(host.appGroup.detail ?? host.appGroup.availability.rawValue)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
        }
    }

    private func setupRow(
        title: String, detail: String, action: String, perform: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
            Button(action, action: perform)
        }
        .padding(.vertical, 2)
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Settings

    private var settingsScreen: some View {
        Form {
            Section("Keyboard") {
                Text("Settings › General › Keyboard › Keyboards › Add New Keyboard… › "
                     + "**Personal Flow**, then tap it and turn on **Allow Full Access**.")
                .font(.footnote)
                Text("Full Access is what lets the keyboard reach this app. Without it the "
                     + "keyboard still types, but the mic key says so instead of pretending.")
                .font(.caption)
                .foregroundStyle(.secondary)
                Button("Open Settings") { openSettings() }
            }

            Section("When the Mac is not reachable") {
                if let availability = host.offlineAvailability {
                    LabeledContent("On-device transcription",
                                   value: availability.isReady ? "Ready" : "Not ready")
                    Text(availability.detail).font(.caption).foregroundStyle(.secondary)
                    if availability.isSupported && !availability.assetsInstalled {
                        if let progress = downloadProgress, progress < 1 {
                            ProgressView(value: progress)
                        } else {
                            Button("Download the English speech model") { downloadModel() }
                        }
                    }
                } else {
                    ProgressView().task { await host.refreshOfflineAvailability() }
                }
                Text("Used only when the Mac cannot be reached. It has no dictionary, no "
                     + "snippets and no cleanup, so anything it writes is marked as such and "
                     + "sent to the Mac properly later.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("The Mac") {
                LabeledContent("Address", value: host.credentials.endpoint.displayText)
                    .font(.footnote)
                LabeledContent("Status", value: reachabilityText)
                if let device = host.credentials.pairedDevice {
                    LabeledContent("Paired as", value: device.deviceName)
                }
                Button("Check now") { Task { await host.refreshReachability() } }
                Button("Change address") {
                    endpointText = host.credentials.endpoint.displayText
                    editingEndpoint = true
                }
                Button("Unpair this iPhone", role: .destructive) { host.unpair() }
            }

            Section("Diagnostics") {
                Text(host.exportText())
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                ShareLink(item: host.exportText()) { Text("Share diagnostics") }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .alert("The Mac's address", isPresented: $editingEndpoint) {
            TextField("https://…", text: $endpointText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let endpoint = DaemonEndpoint(text: endpointText) { host.setEndpoint(endpoint) }
            }
        }
    }

    private var reachabilityText: String {
        switch host.reachability {
        case .reachable: return "Reachable"
        case .unreachable: return "Not reachable"
        case .unauthorized: return "No longer paired"
        case .notPaired: return "Not paired"
        }
    }

    private func downloadModel() {
        downloadProgress = 0
        Task {
            let failure = await host.downloadOfflineModel { fraction in
                Task { @MainActor in downloadProgress = fraction }
            }
            downloadProgress = failure == nil ? 1 : nil
        }
    }
}
#endif
