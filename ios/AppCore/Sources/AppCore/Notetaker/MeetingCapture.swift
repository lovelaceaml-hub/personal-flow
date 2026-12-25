#if os(iOS)
import AVFoundation
import Observation
import PersonalFlowContracts
import UIKit
import UserNotifications

/// Says on the Lock Screen that a meeting stopped recording. It never names the meeting.
private enum MeetingAlert {
    private static let id = "meeting-recording-stopped"

    static func requestPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    static func show(_ alert: MeetingPolicy.Alert) {
        let center = UNUserNotificationCenter.current()
        switch alert {
        case .none: break
        case .recordingStopped:
            let content = UNMutableNotificationContent()
            content.title = "Meeting recording stopped"
            content.body = "A call or another app took the microphone, or it stopped. Open Personal Flow to continue. Everything before that is saved."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        case .clear:
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
    }
}

/// Records one meeting at a time in parts of 20 seconds, and saves it. It belongs to the app and not to a page,
/// so a meeting goes on while the person looks at something else.
@MainActor
@Observable
final class MeetingCapture {
    private(set) var state = MeetingPolicy.State.idle
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Float = 0
    /// Meetings that are not in the library yet. Their recordings are complete on this iPhone.
    private(set) var unfinished: [MeetingRecording] = []
    /// Why it stopped or paused, when the person did not do it.
    private(set) var explanation: String?
    private(set) var current: MeetingRecording?
    /// The meeting being transcribed and saved.
    private(set) var saving: UUID?
    /// The words on screen while it records, until it is saved. Nil while that switch is off.
    private(set) var live: MeetingLiveTranscript?
    @ObservationIgnored private let recorder = DictationRecorder()
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var observers: [ObserverToken] = []
    private let archive: MeetingArchive
    private let coordinator: DictationCoordinator
    private let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PersonalFlow", isDirectory: true)

    private static let partSeconds = 20.0
    private static let resumeHint = "Paused because a call or another app took the microphone. Tap Resume to continue."

    init(archive: MeetingArchive, coordinator: DictationCoordinator) {
        self.archive = archive
        self.coordinator = coordinator
        unfinished = MeetingRecording.unfinished(in: root)
        recorder.onInputChange = { [weak self] in self?.handle(.inputChanged) }
        let center = NotificationCenter.default
        observers = [
            ObserverToken(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                let event: MeetingPolicy.Event = type == .began ? .interrupted : .interruptionEnded
                Task { @MainActor in self?.handle(event) }
            }),
            ObserverToken(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handle(.audioReset) }
            }),
            // iOS may never say that an interruption ended, for example after the app was suspended.
            ObserverToken(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handle(.becameActive) }
            })
        ]
    }

    /// Runs a change and announces it if it stopped the recording.
    private func announcing(_ change: () -> Void) {
        let before = state
        change()
        MeetingAlert.show(MeetingPolicy.alert(from: before, to: state))
    }

    private func handle(_ event: MeetingPolicy.Event) {
        announcing { respond(to: event) }
    }

    private func respond(to event: MeetingPolicy.Event) {
        switch MeetingPolicy.response(to: event, in: state) {
        case .ignore: break
        case .pause: interrupt(Self.resumeHint)
        case .resume: resumeOrExplain()
        case .restart:
            interrupt(Self.resumeHint)
            resumeOrExplain()
        case .rebuildInput:
            do { try recorder.rebuildInput() } catch { interrupt("The microphone stopped. Tap Resume to continue.") }
        }
    }

    private func resumeOrExplain() {
        do {
            try resume()
        } catch { explanation = Self.resumeHint }
    }

    func start(title: String, live: MeetingLiveTranscript? = nil) async throws {
        guard state == .idle else { throw CocoaError(.userCancelled) }
        guard await DictationRecorder.requestMicrophone() else {
            throw NSError(domain: "MeetingCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Personal Flow can’t use the microphone. Allow it in iPhone Settings."])
        }
        let meeting = try MeetingRecording(title: title, root: root)
        current = meeting
        elapsed = 0
        self.live = live
        do {
            try beginPart(of: meeting)
            MeetingAlert.requestPermission()
        } catch {
            current = nil
            self.live = nil
            try? meeting.remove()
            throw error
        }
    }

    private func beginPart(of meeting: MeetingRecording) throws {
        let url = meeting.newPartURL()
        try meeting.beginPart(url, at: elapsed)
        live?.begin(at: elapsed)
        // Called on the recorder's own queue, so it must not belong to the main actor.
        let hear: (@Sendable (Data) -> Void)? = live.map { live in { @Sendable sound in live.hear(sound) } }
        do {
            try recorder.start(to: url, use: .meeting, onPCM16Chunk: hear)
        } catch {
            live?.pause()
            throw error
        }
        state = .recording
        explanation = nil
        startMeter()
    }

    func resume() throws {
        guard let current, state == .paused || state == .interrupted else { return }
        try beginPart(of: current)
        MeetingAlert.show(.clear)
    }

    func pause() {
        stopPart()
        // Also after an interruption, so nothing starts recording again behind the person's back.
        if state != .idle { announcing { state = .paused } }
        explanation = nil
    }

    private func interrupt(_ reason: String) {
        stopPart()
        state = .interrupted
        explanation = reason
    }

    private func stopPart() {
        meter?.cancel()
        meter = nil
        level = 0
        guard state == .recording, let current else { return }
        let audio = recorder.finish()
        live?.pause()
        // If this cannot be written down, the part is still on disk and named in the journal as open.
        try? current.finishPart(audio)
        elapsed = current.journal.activeStart
    }

    private func startMeter() {
        var stall = CaptureStall(now: ProcessInfo.processInfo.systemUptime)
        meter = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let current else { return }
                elapsed = current.journal.activeStart + recorder.capturedSeconds
                let power = 20 * log10(max(recorder.takeLevel(), 0.000_001))
                level = max(0, min(1, (power + 60) / 60))
                if stall.isStalled(captured: elapsed, now: ProcessInfo.processInfo.systemUptime) {
                    announcing { interrupt("The microphone stopped. Tap Resume to continue.") }
                } else if recorder.capturedSeconds >= Self.partSeconds {
                    let next = current.newPartURL()
                    // On failure the recorder stays in the same file, and the next tick tries again.
                    if let audio = try? recorder.rotate(to: next) { try? current.finishPart(audio, next: next) }
                }
            }
        }
    }

    /// Whether the microphone is this meeting's, or its words are being saved.
    func isBusy(_ id: UUID) -> Bool { current?.id == id || saving == id }

    /// Reads what waits on disk again. While the phone is locked it cannot be read.
    func refresh() { unfinished = MeetingRecording.unfinished(in: root) }

    /// Ends the recording, if it still runs. Its audio is complete on disk, the microphone is free, and `save` comes next.
    func finish(_ meeting: MeetingRecording) {
        saving = meeting.id
        guard meeting === current else { return }
        stopPart()
        announcing { state = .idle }
        current = nil
        explanation = nil
    }

    /// Ends the recording and saves the meeting to the library. Returns how many parts could not be read.
    /// After a failure the complete recording waits in `unfinished` for another try.
    func save(_ meeting: MeetingRecording) async throws -> Int {
        let background = BackgroundTime("Save meeting") {} // Progress is on disk after every part.
        defer { background.end() }
        finish(meeting)
        defer {
            saving = nil
            // An older recording can be saved while the next meeting runs, and those words are its own.
            if current == nil { live = nil }
            refresh()
        }
        let unreadable = try await meeting.transcribe { try await coordinator.transcribeMeetingChunk(audioURL: $0) }
        try await archive.save(meeting.journal.record)
        try? meeting.remove()
        return unreadable
    }

    func discard(_ meeting: MeetingRecording) throws {
        if meeting === current {
            meter?.cancel()
            meter = nil
            recorder.cancel()
            live?.pause()
            live = nil
            current = nil
            explanation = nil
            announcing { state = .idle }
        }
        defer { refresh() }
        try meeting.remove()
    }

    #if DEBUG
    /// Looks like a running meeting, for screenshots. The microphone stays off.
    func pretend(title: String, seconds: TimeInterval, live: MeetingLiveTranscript? = nil) throws {
        self.live = live
        current = try MeetingRecording(title: title, root: FileManager.default.temporaryDirectory)
        (state, elapsed, level) = (.recording, seconds, 0.7)
    }
    #endif
}
#endif
