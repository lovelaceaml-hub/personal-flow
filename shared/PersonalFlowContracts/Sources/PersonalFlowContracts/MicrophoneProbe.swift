import Foundation
#if os(iOS)
import AVFoundation
#endif

/// Can a keyboard extension record audio by itself?
///
/// The whole iPhone architecture — open the app, arm a session, then dictate — exists
/// because of one sentence in the plan: *"keyboard extensions cannot record or launch the
/// app"*. Phase 0B tested App Groups, background capture and the command round trip. It
/// never tested **that** sentence. It was taken as given.
///
/// It is the assumption that makes the product worse than the thing it replaces, so it gets
/// measured rather than believed. This probe runs once, in the real keyboard extension, on
/// the real phone, and writes down exactly how far it gets:
///
/// 1. Is a record permission already granted to the containing app?
/// 2. Will `AVAudioSession.setActive(true)` succeed inside the extension?
/// 3. Will an `AVAudioEngine` with an input tap actually start and deliver buffers?
///
/// Step 3 is the one that matters. Buffers arriving means the ceremony can go.
///
/// Note for whoever reads this later: App Store review rules are irrelevant here. This app
/// is signed with Anthony's own free account and installed by cable. Only a technical block
/// counts, and only a measurement can tell us whether there is one.
///
/// It lives in the SHARED package, not in KeyboardCore, because the keyboard writes the
/// result and the **app** has to be the one to report it. `devicectl` resolves
/// `appGroupDataContainer` to a different container than the one the app actually gets
/// (verified 2026-08-06: the app reported container 4EC46CAC… as `ok` while devicectl
/// listed an empty one), so the App Group cannot be read from the Mac. The app can read it
/// perfectly well, and the app's own container CAN be read from the Mac — so the result
/// travels keyboard → App Group → app → diagnostics.json → here.
public struct MicrophoneProbe: Codable, Sendable, Equatable {

    public enum Outcome: String, Codable, Sendable {
        case notAttempted = "not_attempted"
        case noPermission = "no_permission"
        case sessionRefused = "session_refused"
        case engineRefused = "engine_refused"
        case noBuffers = "no_buffers"
        case works
    }

    public let outcome: Outcome
    public let permission: String
    public let framesSeen: UInt64
    public let sampleRate: Double
    public let detail: String
    public let at: Date

    public var summary: String {
        switch outcome {
        case .works: return "mic WORKS in the keyboard (\(framesSeen) frames @ \(Int(sampleRate)) Hz)"
        default: return "mic \(outcome.rawValue): \(detail)"
        }
    }

    enum CodingKeys: String, CodingKey {
        case outcome, permission, detail, at
        case framesSeen = "frames_seen"
        case sampleRate = "sample_rate"
    }

    // MARK: - Running it

#if os(iOS)

    /// Where the result is written so it can be read off the device without asking Anthony
    /// to squint at a keyboard: `<App Group>/mic-probe.json`.
    public static func resultURL(container: URL) -> URL {
        container.appendingPathComponent("mic-probe.json", isDirectory: false)
    }

    public static func lastResult() -> MicrophoneProbe? {
        guard let container = AppGroup.containerURL(),
              let data = try? Data(contentsOf: resultURL(container: container))
        else { return nil }
        return try? ContractCoding.decoder.decode(MicrophoneProbe.self, from: data)
    }

    /// Runs the probe and records the result. Deliberately short — under a second of audio —
    /// and it tears everything down afterwards, so it cannot leave the microphone open.
    @discardableResult
    public static func run() async -> MicrophoneProbe {
        let permission = AVAudioApplication.shared.recordPermission
        let permissionName: String
        switch permission {
        case .granted: permissionName = "granted"
        case .denied: permissionName = "denied"
        case .undetermined: permissionName = "undetermined"
        @unknown default: permissionName = "unknown"
        }

        func finish(_ outcome: Outcome, frames: UInt64 = 0, rate: Double = 0, detail: String) -> MicrophoneProbe {
            let probe = MicrophoneProbe(
                outcome: outcome, permission: permissionName, framesSeen: frames,
                sampleRate: rate, detail: detail, at: Date()
            )
            if let container = AppGroup.containerURL(),
               let data = try? ContractCoding.encoder.encode(probe) {
                try? AppGroupIO.writeAtomically(data, to: resultURL(container: container))
            }
            return probe
        }

        // A keyboard extension cannot show a permission prompt that makes any sense, so the
        // probe never asks — it reports what the containing app was already granted. If the
        // app has been opened once and allowed the microphone, this is `granted`.
        guard permission == .granted else {
            return finish(.noPermission, detail: "record permission is \(permissionName)")
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
        } catch {
            return finish(.sessionRefused, detail: error.localizedDescription)
        }
        defer { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            return finish(.engineRefused, detail: "input format \(format.sampleRate) Hz / \(format.channelCount) ch")
        }

        let counter = FrameCounter()
        // @Sendable and no captured actor-isolated object: the Phase 0B lesson.
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [counter] buffer, _ in
            counter.add(UInt64(buffer.frameLength))
        }
        defer { input.removeTap(onBus: 0) }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            return finish(.engineRefused, rate: format.sampleRate, detail: error.localizedDescription)
        }
        defer { engine.stop() }

        try? await Task.sleep(nanoseconds: 700_000_000)
        let frames = counter.value

        guard frames > 0 else {
            return finish(.noBuffers, rate: format.sampleRate,
                          detail: "the engine started but no audio arrived")
        }
        return finish(.works, frames: frames, rate: format.sampleRate, detail: "ok")
    }
#endif
}

#if os(iOS)
private final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: UInt64 = 0
    func add(_ count: UInt64) { lock.withLock { frames += count } }
    var value: UInt64 { lock.withLock { frames } }
}
#endif
