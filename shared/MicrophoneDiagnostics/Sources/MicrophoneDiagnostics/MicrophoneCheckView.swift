import AVFoundation
import PersonalFlowContracts
import SwiftUI

/// The tap never crosses to the UI actor or retains PCM. Only the meter and
/// summary are shared with the UI, which reads them ten times a second.
private final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: MicrophoneHealth.Accumulator

    init(rate: Double) { values = .init(sampleRate: rate) }

    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        lock.withLock {
            values.append(samples, sampleTime: time.isSampleTimeValid ? time.sampleTime : nil)
        }
    }

    var snapshot: MicrophoneHealth.Accumulator { lock.withLock { values } }
}

/// Capture runs only after the host grants exclusive use of the audio route.
@MainActor
public struct MicrophoneCheckView: View {
    private let begin: @MainActor () -> Bool
    private let end: @MainActor () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var remaining = 6
    @State private var level = 0.0
    @State private var report: MicrophoneHealth.Report?
    @State private var message: String?
    @State private var task: Task<Void, Never>?
    @State private var engine: AVAudioEngine?
    @State private var ownsAudio = false
    #if os(iOS)
    @State private var priorSession: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    #endif

    public init(begin: @escaping @MainActor () -> Bool, end: @escaping @MainActor () -> Void) {
        self.begin = begin
        self.end = end
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Microphone check", systemImage: "waveform").font(.headline)
            Text("Speak normally for six seconds. This checks that you are loud enough, not too loud, and that no sound is missing. No audio is saved or sent.")
                .font(.callout).foregroundStyle(.secondary)
            if task != nil {
                if ownsAudio {
                    ProgressView(value: min(1, level.squareRoot() * 2))
                        .accessibilityLabel("Input level")
                    Text("Listening… \(remaining) seconds remaining")
                        .font(.subheadline).monospacedDigit()
                }
                Button("Cancel") { cancel() }
            } else {
                Button("Start microphone check") { start() }
                    .flowProminent()
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let report { result(report) }
        }
        .padding()
        .onDisappear { cancel() }
        .onChange(of: phase) { _, next in
            if next == .background { cancel() }
        }
    }

    private func result(_ report: MicrophoneHealth.Report) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if report.isClipping {
                Label("Too loud, so some sound was lost. Move back from the microphone or lower the input level.", systemImage: "speaker.wave.3")
            } else if report.isTooQuiet {
                Label("Too quiet. Move closer to the microphone or raise the input level.", systemImage: "speaker.slash")
            }
            if report.hasDropouts || report.durationSeconds < 5.4 {
                Label("Some sound is missing. Check the microphone's connection and try again.", systemImage: "waveform")
            } else if !report.isClipping && !report.isTooQuiet {
                Label("Your microphone sounds good.", systemImage: "checkmark.circle")
            }
            Text(String(format: "Average level %.0f%% · Loudest %.0f%% · %.0f seconds",
                        report.rms * 100, report.peak * 100, report.durationSeconds))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
    }

    private func start() {
        guard task == nil else { return }
        report = nil
        message = nil
        remaining = 6
        level = 0
        task = Task { @MainActor in
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            guard !Task.isCancelled else { return }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                message = "Allow microphone access in Privacy & Security, then try again."
                task = nil
                return
            }
            guard begin() else {
                message = "Audio is busy. Finish recording or playing audio and try again."
                task = nil
                return
            }
            ownsAudio = true
            do {
                let meter = try startCapture()
                let clock = ContinuousClock()
                let start = clock.now
                for tick in 1...60 {
                    try await clock.sleep(until: start.advanced(by: .milliseconds(100 * tick)))
                    try Task.checkCancellation()
                    guard engine?.isRunning == true else { throw CheckError.interrupted }
                    level = meter.snapshot.level
                    remaining = max(1, 6 - tick / 10)
                }
                cleanup()
                report = meter.snapshot.report
                if report == nil { message = "No usable input. Check your microphone and try again." }
            } catch is CancellationError {
                // cancel() already released this session. A new check may now own the engine.
                return
            } catch {
                cleanup()
                message = "Microphone unavailable or interrupted. Check your audio input and try again."
            }
        }
    }

    private enum CheckError: Error { case noInput, interrupted }

    private func startCapture() throws -> Meter {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        priorSession = (session.category, session.mode, session.categoryOptions)
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        #endif
        let audio = AVAudioEngine()
        let input = audio.inputNode
        let source = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0, format.channelCount > 0,
              (8_000...192_000).contains(format.sampleRate), format.commonFormat == .pcmFormatFloat32,
              !format.isInterleaved || format.channelCount == 1 else { throw CheckError.noInput }
        let meter = Meter(rate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [meter] buffer, time in
            meter.append(buffer, at: time)
        }
        engine = audio
        try audio.start()
        return meter
    }

    private func cancel() {
        guard let task else { return }
        task.cancel()
        cleanup()
        message = "Microphone check cancelled."
    }

    private func cleanup() {
        task = nil
        guard ownsAudio else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        if let priorSession {
            try? session.setCategory(priorSession.0, mode: priorSession.1, options: priorSession.2)
            self.priorSession = nil
        }
        #endif
        ownsAudio = false
        end()
    }
}
