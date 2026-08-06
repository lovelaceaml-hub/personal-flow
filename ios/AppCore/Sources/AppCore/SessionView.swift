#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// The Phase 0B evidence screen. Everything on it exists to make one of the phase's gates
/// visible and exportable — this is a feasibility harness, not the Phase 3 product UI.
public struct SessionView: View {
    @ObservedObject private var host: SessionHost
    @State private var capability: CapabilityReport?
    @State private var collecting = false

    public init(host: SessionHost) {
        self.host = host
    }

    public var body: some View {
        NavigationStack {
            List {
                captureSection
                appGroupSection
                capabilitySection
                logSection
            }
            .navigationTitle("Personal Flow 0B")
            .toolbar {
                ShareLink(item: exportText) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }

    // MARK: - Capture (gate: foreground-started background capture)

    private var captureSection: some View {
        Section("Capture") {
            LabeledContent("State", value: host.state.rawValue)
            LabeledContent("Microphone", value: host.microphoneAuthorized ? "granted" : "not granted")
            LabeledContent("Captured", value: String(format: "%.1f s", host.capture.secondsCaptured))
            LabeledContent("…while backgrounded") {
                // THE background-capture proof: this number must keep climbing while the
                // app is off screen. If it stays at 0, the gate has failed.
                Text(String(format: "%.1f s", host.capture.secondsCapturedWhileBackgrounded))
                    .foregroundStyle(host.capture.secondsCapturedWhileBackgrounded > 0 ? .green : .secondary)
                    .monospacedDigit()
            }
            LabeledContent("Sample rate", value: "\(Int(host.capture.sampleRate)) Hz")
            LabeledContent("Memory", value: host.memory.summary)

            Button(host.state == .recording ? "Stop capture" : "Start capture (foreground only)") {
                // Unconditional trace: if this line never appears in the Log, the tap
                // gesture itself is not reaching SwiftUI's Button action — a hit-testing
                // problem, not something inside SessionHost. Diagnostic added 2026-08-05
                // after the button produced zero effect on real hardware.
                host.log("button tapped (state=\(host.state.rawValue))")
                if host.state == .recording {
                    host.stopCapture(reason: "manual")
                } else {
                    host.startCapture()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!host.microphoneAuthorized)
        }
    }

    // MARK: - App Group (the HARD gate)

    private var appGroupSection: some View {
        Section("App Group — hard gate") {
            LabeledContent("Status") {
                Text(host.appGroup.availability.rawValue)
                    .foregroundStyle(host.appGroup.isUsable ? .green : .red)
                    .bold()
            }
            if let path = host.appGroup.containerPath {
                Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if let detail = host.appGroup.detail {
                Text(detail).font(.caption).foregroundStyle(.red)
            }
            LabeledContent("Commands processed", value: "\(host.commandsProcessed)")
            Button("Drain command files now") { host.drainCommands() }
        }
    }

    // MARK: - Capabilities (gate: SpeechTranscriber / Foundation Models log)

    private var capabilitySection: some View {
        Section("On-device capabilities") {
            if let capability {
                LabeledContent("Device", value: capability.device.identifier)
                LabeledContent("iOS", value: capability.device.systemVersion)
                LabeledContent("SpeechTranscriber", value: capability.speech.isAvailable ? "available" : "unavailable")
                LabeledContent("English installed", value: capability.speech.englishInstalled ? "yes" : "no")
                LabeledContent("Assets", value: capability.speech.assetStatus)
                LabeledContent("Needs download", value: capability.speech.installationRequired ? "yes" : "no")
                LabeledContent("Foundation Models", value: capability.foundationModels.availability)
            } else {
                Button(collecting ? "Collecting…" : "Collect capability report") {
                    collecting = true
                    Task {
                        capability = await CapabilityReport.collect()
                        collecting = false
                    }
                }
                .disabled(collecting)
            }
        }
    }

    private var logSection: some View {
        Section("Log") {
            ForEach(host.events) { event in
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.text).font(.caption)
                    Text(event.at, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var exportText: String {
        var text = host.exportText()
        if let capability {
            text += "\n\n--- capability report ---\n" + capability.jsonText()
        }
        return text
    }
}
#endif
