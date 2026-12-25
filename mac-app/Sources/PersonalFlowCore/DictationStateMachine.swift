import Foundation
import PersonalFlowContracts

/// Monotonic seconds, as produced by `ProcessInfo.processInfo.systemUptime`.
///
/// The machine NEVER reads a clock itself — every timestamp is an input. That is what makes
/// the hold-vs-tap discrimination deterministic in tests instead of flaky, and it also means
/// a wall-clock change (NTP, sleep) can never make a hold look like a tap.
public typealias Timestamp = Double

/// How a recording was started. Both modes feed the identical pipeline.
public enum InputMode: String, Sendable, Equatable {
    /// Hold the hotkey, speak, release. The default.
    case hold
    /// Tap-tap to start, the key is released and recording continues, single tap to stop.
    case handsFree
}

public enum DictationState: Equatable, Sendable {
    case idle
    /// The microphone is live. `awaitingSecondTap` is true for the short window after a
    /// quick tap, while the machine still does not know whether hands-free was intended.
    case recording(requestID: UUID, mode: InputMode, awaitingSecondTap: Bool)
    /// The wav is being closed on disk. The file is NOT sent until it is.
    case finalizing(requestID: UUID)
    /// The request is in flight.
    case transcribing(requestID: UUID)
    /// Terminal. Never transitions to a paste. Cleared only by an explicit user action.
    case error(DictationError)
}

/// Everything the OS shell must do. The machine decides; the shell obeys and reports back.
public enum DictationEffect: Equatable, Sendable {
    case startRecording(requestID: UUID)
    /// A double click: listen for one command for the Mac. The dictation it began is gone already.
    case startControl(at: Timestamp)
    /// Arm a timer that will feed `.maxDurationReached`, the stop at `maxRecordingSeconds`.
    case armMaxDuration(requestID: UUID, deadline: Timestamp)
    /// Arm the tap-tap window; feed `.tapWindowExpired` when it passes.
    case armTapWindow(requestID: UUID, deadline: Timestamp)
    case modeEngaged(requestID: UUID, mode: InputMode)
    /// Stop the engine and CLOSE the file. Report back with `.audioReady` / `.audioFailed`.
    case finalizeRecording(requestID: UUID)
    /// POST the (already closed) wav.
    case submit(requestID: UUID)
    /// Stop recording or abandon the request, and leave the wav in History with Retry. An answer
    /// that still arrives is discarded.
    case keepRecording(requestID: UUID)
    /// Delete the wav. Emitted for a short cancel, or when the capture holds no speech.
    /// Any other failure keeps it, because that audio is what makes Retry possible.
    case deleteRecording(requestID: UUID)
    case paste(requestID: UUID, text: String)
    /// Paste Last. Always goes to the app in front, whatever the original dictation was for.
    case pasteAgain(requestID: UUID, text: String)
    case replaceWithRaw(requestID: UUID, rawText: String)
    case presentError(DictationError)
    /// A short user-visible sentence that is not an error.
    case notify(String)
}

public enum DictationEvent: Sendable {
    case quickNoteRequested(at: Timestamp)
    case hotkeyDown(at: Timestamp)
    case hotkeyUp(at: Timestamp)
    /// The mouse button or mapped shortcut of `HotkeyBindings.clickToDictate`.
    case clickDown(at: Timestamp)
    case clickUp(at: Timestamp)
    /// macOS did not report events for a while, and the button is no longer down.
    case clickReleaseMissed(at: Timestamp)
    /// Another key went down while the dictation key was held.
    case triggerUsedInShortcut(at: Timestamp)
    case escPressed(at: Timestamp)
    case tapWindowExpired(requestID: UUID, at: Timestamp)
    case maxDurationReached(requestID: UUID, at: Timestamp)
    /// The wav is fully written and closed.
    case audioReady(requestID: UUID, at: Timestamp)
    case audioFailed(requestID: UUID, error: DictationError, at: Timestamp)
    case responseReceived(requestID: UUID, response: DictateResponse, at: Timestamp)
    case requestFailed(requestID: UUID, error: DictationError, at: Timestamp)
    /// Menu → Retry. Re-POSTs the wav that is still on disk.
    case retryRequested(at: Timestamp)
    case stopRequested(at: Timestamp)
    /// The text went into an app, by itself or through Paste Last. Not sent when it was only copied.
    case pasted(requestID: UUID, at: Timestamp)
    case pasteLastRequested(at: Timestamp)
    case permissionsChanged(PermissionState, at: Timestamp)
}

public struct PermissionState: Equatable, Sendable {
    public var microphoneGranted: Bool
    public var accessibilityGranted: Bool

    public init(microphoneGranted: Bool, accessibilityGranted: Bool) {
        self.microphoneGranted = microphoneGranted
        self.accessibilityGranted = accessibilityGranted
    }

    /// Optimistic default so the machine does not block dictation before the shell has had
    /// a chance to look. The shell publishes the real values at launch and on every wake.
    public static let unknown = PermissionState(microphoneGranted: true, accessibilityGranted: true)

    public var canDictate: Bool { microphoneGranted && accessibilityGranted }

    /// The single most important missing grant, for the menu's missing-permission state.
    public var missing: MissingPermission? {
        if !microphoneGranted { return .microphone }
        if !accessibilityGranted { return .accessibility }
        return nil
    }
}

public enum MissingPermission: String, Sendable, Equatable {
    case microphone
    case accessibility
}

/// What the menu bar shows. Derived purely from state + permissions so the icon can never
/// disagree with what the machine is actually doing.
public enum MenuStatus: Equatable, Sendable {
    case idle
    case recording(InputMode)
    case working
    case error(ErrorCode)
    case needsPermission(MissingPermission)
}

/// Timing rules for hold-vs-tap. Injectable so tests are deterministic.
public struct DictationTiming: Sendable, Equatable {
    /// A key-down/key-up shorter than this is a TAP; longer is a HOLD.
    public var holdThreshold: TimeInterval
    /// After a tap, the second tap must BEGIN within this window to mean "hands-free".
    public var tapWindow: TimeInterval
    public var maxRecordingSeconds: TimeInterval
    /// A key pressed this soon after the trigger means a keyboard shortcut such as Fn+arrow.
    /// Any later and he is dictating, and a stray key must not throw the words away.
    public static let shortcutWindow: TimeInterval = 1
    /// Esc is pressed for many other reasons. From this length on, a cancelled recording is kept in
    /// History instead of deleted.
    public static let keepOnCancel = DictationCoordinator.keepOnCancel
    /// A click trigger released sooner was a click and leaves the recording on. Longer than for the key,
    /// because a wheel is stiff, and a slow click taken for a hold would end the recording at once.
    public var clickHoldThreshold: TimeInterval
    /// Two presses that begin this close together are a double click. The same as macOS uses by default.
    public var doubleClickWindow: TimeInterval
    /// Presses without a release between them are key repeat, unless they are further apart than the
    /// slowest repeat macOS offers. Then the release was lost.
    static let slowestRepeat: TimeInterval = 2

    public init(holdThreshold: TimeInterval = 0.22, tapWindow: TimeInterval = 0.36, maxRecordingSeconds: TimeInterval = 1200,
                clickHoldThreshold: TimeInterval = 0.4, doubleClickWindow: TimeInterval = 0.5) {
        self.clickHoldThreshold = clickHoldThreshold
        self.doubleClickWindow = doubleClickWindow
        self.holdThreshold = holdThreshold
        self.tapWindow = tapWindow
        self.maxRecordingSeconds = maxRecordingSeconds
    }

    public static let `default` = DictationTiming()
}

/// The pure heart of the Mac app. No AppKit, no clock, no I/O, no network.
///
/// Hold vs hands-free, in one paragraph:
/// the microphone starts on the FIRST key-down either way, so nothing Anthony says is ever
/// lost while the machine works out which gesture he meant. If he holds the key longer than
/// `holdThreshold` (220 ms) and releases, that was a hold → stop and submit. If he releases
/// sooner it was a tap, and recording KEEPS RUNNING while the machine waits `tapWindow`
/// (360 ms) for a second tap. A second tap arriving in that window means hands-free: the
/// key is released and recording continues until a later single tap stops it. No second tap
/// means a stray brush of the key, and the recording is silently discarded — deliberately
/// not submitted, because sending 200 ms of room tone would paste garbage.
///
/// The click trigger, a mouse button or a mapped shortcut, has gestures of its own: a click starts and
/// the next one stops, holding records until the release, and a double click drops the recording that its
/// first click began. A mapping may send only a short pulse, so nothing depends on the key staying down.
public struct DictationStateMachine: Sendable {
    public private(set) var state: DictationState = .idle
    public private(set) var permissions: PermissionState
    public let timing: DictationTiming

    /// Kept so Paste Last Dictation works after the state has moved on.
    public private(set) var lastDictation: LastDictation?
    /// The request whose wav is still on disk after a failure, i.e. what Retry re-POSTs.
    public private(set) var retryableRequestID: UUID?

    private var keyDownAt: Timestamp?
    private var recordingStartedAt: Timestamp = 0
    /// Set when a key-up belongs to a gesture the machine has already consumed (the second
    /// half of a tap-tap, or the tap that stops hands-free) and must not be acted on again.
    private var ignoreNextHotkeyUp = false
    private let makeRequestID: @Sendable () -> UUID

    /// The last press of the click trigger that began this recording and was not released yet.
    private var clickDownAt: Timestamp?
    /// When a click began this recording. Nil when the key did.
    private var clickStartedAt: Timestamp?
    /// Presses before this belong to a gesture that is already over.
    private var clicksIgnoredUntil: Timestamp = -.infinity

    private var backtrackWindow = BacktrackWindow()

    public struct LastDictation: Equatable, Sendable {
        public let requestID: UUID
        public let text: String
        public let rawText: String
        public let polished: Bool

        public init(requestID: UUID, text: String, rawText: String = "", polished: Bool) {
            self.requestID = requestID
            self.text = text
            self.rawText = rawText.isEmpty ? text : rawText
            self.polished = polished
        }
    }

    /// `makeRequestID` is injected so tests can assert on stable ids.
    public init(
        timing: DictationTiming = .default,
        permissions: PermissionState = .unknown,
        makeRequestID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.timing = timing
        self.permissions = permissions
        self.makeRequestID = makeRequestID
    }

    public var menuStatus: MenuStatus {
        if let missing = permissions.missing, !isBusy { return .needsPermission(missing) }
        switch state {
        case .idle: return .idle
        case .recording(_, let mode, _): return .recording(mode)
        case .finalizing, .transcribing: return .working
        case .error(let error): return .error(error.code)
        }
    }

    /// True while audio or a request is in flight — used so a permission change discovered
    /// mid-dictation does not yank the menu out from under a live recording.
    public var isBusy: Bool {
        switch state {
        case .recording, .finalizing, .transcribing: return true
        case .idle, .error: return false
        }
    }

    public var currentRequestID: UUID? {
        switch state {
        case .idle, .error: return nil
        case .recording(let id, _, _), .finalizing(let id), .transcribing(let id): return id
        }
    }

    @discardableResult
    public mutating func handle(_ event: DictationEvent) -> [DictationEffect] {
        switch event {
        case .quickNoteRequested(let now):
            guard !isBusy else { return [] }
            var effects = hotkeyDown(now)
            guard case .recording(let id, _, _) = state else { return effects }
            state = .recording(requestID: id, mode: .handsFree, awaitingSecondTap: false)
            keyDownAt = nil
            effects.append(.modeEngaged(requestID: id, mode: .handsFree))
            return effects
        case .hotkeyDown(let now): return hotkeyDown(now)
        case .hotkeyUp(let now): return hotkeyUp(now)
        case .clickDown(let now): return clickDown(now)
        case .clickUp(let now): return clickUp(now)
        case .clickReleaseMissed: return clickReleaseMissed()
        case .triggerUsedInShortcut(let now):
            guard case .recording(_, .hold, _) = state, let keyDownAt,
                  now - keyDownAt < DictationTiming.shortcutWindow else { return [] }
            return escape(now)
        case .escPressed(let now): return escape(now)
        case .tapWindowExpired(let requestID, _): return tapWindowExpired(requestID)
        case .maxDurationReached(let requestID, _): return maxDurationReached(requestID)
        case .audioReady(let requestID, _): return audioReady(requestID)
        case .audioFailed(let requestID, let error, _): return audioFailed(requestID, error)
        case .responseReceived(let requestID, let response, _): return responseReceived(requestID, response)
        case .requestFailed(let requestID, let error, _): return requestFailed(requestID, error)
        case .retryRequested: return retry()
        case .stopRequested: return stopNow()
        case .pasted(let requestID, let now):
            if lastDictation?.requestID == requestID { backtrackWindow.pasted(requestID: requestID, at: now) }
            return []
        case .pasteLastRequested(let now): return pasteLast(at: now)
        case .permissionsChanged(let permissions, _):
            self.permissions = permissions
            return []
        }
    }

    // MARK: - Hotkey

    private mutating func hotkeyDown(_ now: Timestamp) -> [DictationEffect] {
        switch state {
        case .idle, .error:
            // Starting a new dictation is an explicit user action, so it clears a stale
            // error. Nothing else does it implicitly.
            guard permissions.canDictate else {
                let error = permissions.microphoneGranted
                    ? DictationError.accessibilityDenied()
                    : DictationError.microphoneDenied()
                state = .error(error)
                return [.presentError(error)]
            }
            let requestID = makeRequestID()
            state = .recording(requestID: requestID, mode: .hold, awaitingSecondTap: false)
            keyDownAt = now
            clickDownAt = nil
            clickStartedAt = nil
            recordingStartedAt = now
            ignoreNextHotkeyUp = false
            return [
                .startRecording(requestID: requestID),
                .armMaxDuration(requestID: requestID, deadline: now + timing.maxRecordingSeconds)
            ]

        case .recording(let requestID, _, awaitingSecondTap: true):
            // Second tap inside the window → hands-free. Recording never stopped, so the
            // words spoken during the gesture are already in the file.
            state = .recording(requestID: requestID, mode: .handsFree, awaitingSecondTap: false)
            keyDownAt = now
            ignoreNextHotkeyUp = true
            return [.modeEngaged(requestID: requestID, mode: .handsFree)]

        case .recording(let requestID, .handsFree, awaitingSecondTap: false):
            // A single tap while hands-free is the stop gesture. Acting on key-DOWN keeps
            // the feedback immediate; its key-up is then ignored.
            state = .finalizing(requestID: requestID)
            keyDownAt = nil
            ignoreNextHotkeyUp = true
            return [.finalizeRecording(requestID: requestID)]

        case .recording(_, .hold, awaitingSecondTap: false):
            // Key repeat / a duplicate down from the tap while the key is already held.
            return []

        case .finalizing, .transcribing:
            // Deliberately does NOT start a second dictation: the machine tracks one request
            // at a time, and starting another here would make the in-flight answer stale and
            // silently throw away what he just said. Warm ASR makes this window very short.
            return [.notify(Self.busyMessage)]
        }
    }

    private mutating func hotkeyUp(_ now: Timestamp) -> [DictationEffect] {
        if ignoreNextHotkeyUp {
            ignoreNextHotkeyUp = false
            return []
        }
        guard case .recording(let requestID, .hold, awaitingSecondTap: false) = state,
              let downAt = keyDownAt else {
            return []
        }
        if now - downAt >= timing.holdThreshold {
            state = .finalizing(requestID: requestID)
            keyDownAt = nil
            return [.finalizeRecording(requestID: requestID)]
        }
        // A tap. Keep recording and wait to see whether a second tap follows.
        state = .recording(requestID: requestID, mode: .hold, awaitingSecondTap: true)
        let deadline = now + timing.tapWindow
        return [.armTapWindow(requestID: requestID, deadline: deadline)]
    }

    // MARK: - Click trigger

    private mutating func clickDown(_ now: Timestamp) -> [DictationEffect] {
        guard now >= clicksIgnoredUntil else {
            // Some mappings repeat the whole press while the button is down. A burst counts once.
            clicksIgnoredUntil = now + timing.doubleClickWindow
            return []
        }
        switch state {
        case .idle, .error:
            let effects = hotkeyDown(now)
            guard case .recording = state else { return effects }
            // The key did not begin this, so its release must not end it.
            keyDownAt = nil
            clickDownAt = now
            clickStartedAt = now
            return effects

        case .recording(let requestID, let mode, let awaitingSecondTap):
            if let downAt = clickDownAt {
                clickDownAt = now
                guard now - downAt > DictationTiming.slowestRepeat else { return [] }
                return finishByClick(requestID, now)
            }
            if let clickStartedAt, now - clickStartedAt <= timing.doubleClickWindow {
                state = .idle
                clicksIgnoredUntil = now + timing.doubleClickWindow
                return [.deleteRecording(requestID: requestID), .startControl(at: now)]
            }
            if awaitingSecondTap {
                // The key was tapped just before. The click settles that the recording stays on.
                state = .recording(requestID: requestID, mode: .handsFree, awaitingSecondTap: false)
                keyDownAt = nil
                return [.modeEngaged(requestID: requestID, mode: .handsFree)]
            }
            // While the key is held, the key decides.
            return mode == .hold ? [] : finishByClick(requestID, now)

        case .finalizing, .transcribing:
            return [.notify(Self.busyMessage)]
        }
    }

    private mutating func finishByClick(_ requestID: UUID, _ now: Timestamp) -> [DictationEffect] {
        state = .finalizing(requestID: requestID)
        keyDownAt = nil
        clickDownAt = nil
        // A double click to stop must not begin the next recording.
        clicksIgnoredUntil = now + timing.doubleClickWindow
        return [.finalizeRecording(requestID: requestID)]
    }

    private mutating func clickUp(_ now: Timestamp) -> [DictationEffect] {
        guard clickDownAt != nil else { return [] }
        clickDownAt = nil
        guard case .recording(let requestID, .hold, _) = state, let clickStartedAt else { return [] }
        if now - clickStartedAt >= timing.clickHoldThreshold {
            state = .finalizing(requestID: requestID)
            return [.finalizeRecording(requestID: requestID)]
        }
        state = .recording(requestID: requestID, mode: .handsFree, awaitingSecondTap: false)
        return [.modeEngaged(requestID: requestID, mode: .handsFree)]
    }

    /// Nobody knows how long it was held. The recording stays on until the next click, so no word is cut off.
    private mutating func clickReleaseMissed() -> [DictationEffect] {
        guard clickDownAt != nil else { return [] }
        clickDownAt = nil
        guard case .recording(let requestID, .hold, _) = state else { return [] }
        state = .recording(requestID: requestID, mode: .handsFree, awaitingSecondTap: false)
        return [.modeEngaged(requestID: requestID, mode: .handsFree)]
    }

    private mutating func tapWindowExpired(_ requestID: UUID) -> [DictationEffect] {
        guard case .recording(let current, _, awaitingSecondTap: true) = state, current == requestID else {
            return [] // A timer from a gesture that has already been resolved.
        }
        // One stray tap. Silent discard: no error, no paste, no half-second of noise sent
        // for transcription. Nothing was ever shown, so nothing needs to be explained.
        state = .idle
        keyDownAt = nil
        return [.deleteRecording(requestID: requestID)]
    }

    private mutating func maxDurationReached(_ requestID: UUID) -> [DictationEffect] {
        guard case .recording(let current, _, _) = state, current == requestID else { return [] }
        state = .finalizing(requestID: requestID)
        keyDownAt = nil
        // In hold mode the key is probably still down; its eventual key-up lands in
        // .finalizing and is ignored there.
        ignoreNextHotkeyUp = true
        let minutes = Int(timing.maxRecordingSeconds / 60)
        return [
            .finalizeRecording(requestID: requestID),
            .notify("Reached the \(minutes)-minute limit. Sending what was recorded.")
        ]
    }

    private mutating func escape(_ now: Timestamp) -> [DictationEffect] {
        switch state {
        case .recording(let requestID, _, _):
            ignoreNextHotkeyUp = true // the hotkey may still be held down
            return cancelRecording(requestID, now)

        case .finalizing(let requestID):
            return cancelRecording(requestID, now)

        case .transcribing(let requestID):
            state = .idle
            keyDownAt = nil
            // He finished speaking on purpose, so whatever its length these are words he wanted.
            return [.keepRecording(requestID: requestID)]

        case .idle:
            return []

        case .error:
            // An error is terminal and needs an explicit action (Retry, or simply starting
            // the next dictation). Esc is pressed for a hundred other
            // reasons; letting it wipe the one message explaining a failure would hide it.
            return []
        }
    }

    private mutating func cancelRecording(_ requestID: UUID, _ now: Timestamp) -> [DictationEffect] {
        state = .idle
        keyDownAt = nil
        return now - recordingStartedAt >= DictationTiming.keepOnCancel
            ? [.keepRecording(requestID: requestID)]
            : [.deleteRecording(requestID: requestID)]
    }

    // MARK: - Audio

    private mutating func audioReady(_ requestID: UUID) -> [DictationEffect] {
        guard case .finalizing(let current) = state, current == requestID else {
            // Cancelled while the file was closing: the bytes exist, nobody wants them.
            if currentRequestID != requestID {
                return [.deleteRecording(requestID: requestID)]
            }
            return []
        }
        state = .transcribing(requestID: requestID)
        return [.submit(requestID: requestID)]
    }

    private mutating func audioFailed(_ requestID: UUID, _ error: DictationError) -> [DictationEffect] {
        guard currentRequestID == requestID else { return [] }
        state = .error(error)
        keyDownAt = nil
        // The shell marks the failure retryable when the file holds speech. It is never sent
        // or pasted by itself, because part of what he said may be missing.
        retryableRequestID = error.retryable ? requestID : nil
        return error.retryable
            ? [.presentError(error)]
            : [.deleteRecording(requestID: requestID), .presentError(error)]
    }

    // MARK: - Network

    private mutating func responseReceived(_ requestID: UUID, _ response: DictateResponse) -> [DictationEffect] {
        guard case .transcribing(let current) = state, current == requestID else {
            // STALE. An answer for a dictation that was cancelled, superseded, or already
            // finished must never reach the pasteboard.
            return []
        }
        guard response.requestID == requestID else {
            // Never paste a response from a different request.
            let error = DictationError.staleResponse(requestID: requestID)
            state = .error(error)
            retryableRequestID = requestID
            return [.presentError(error)]
        }
        state = .idle
        retryableRequestID = nil
        backtrackWindow.reset()
        lastDictation = LastDictation(requestID: requestID, text: response.text, rawText: response.rawText, polished: response.polished)
        return [.paste(requestID: requestID, text: response.text)]
    }

    private mutating func requestFailed(_ requestID: UUID, _ error: DictationError) -> [DictationEffect] {
        guard case .transcribing(let current) = state, current == requestID else { return [] }
        state = .error(error)
        // The wav stays on disk — that is the whole promise of capture-to-disk-first.
        retryableRequestID = error.retryable ? requestID : nil
        return [.presentError(error)]
    }

    private mutating func retry() -> [DictationEffect] {
        guard !isBusy else { return [.notify(Self.busyMessage)] }
        guard case .error = state, let requestID = retryableRequestID else {
            return [.notify("There is no saved recording to retry.")]
        }
        state = .transcribing(requestID: requestID)
        return [.submit(requestID: requestID)]
    }

    private mutating func stopNow() -> [DictationEffect] {
        guard case .recording(let requestID, _, _) = state else { return [] }
        state = .finalizing(requestID: requestID)
        keyDownAt = nil
        ignoreNextHotkeyUp = true
        return [.finalizeRecording(requestID: requestID)]
    }

    // MARK: - Menu actions

    private mutating func pasteLast(at now: Timestamp) -> [DictationEffect] {
        guard let last = lastDictation else {
            return [.notify("No dictation to paste yet.")]
        }
        guard !isBusy else {
            // Pasting into the app he is dictating into, mid-dictation, is never what he meant.
            return [.notify("Finish the current dictation first.")]
        }
        // Also without a writing service: lists, spelling and spoken marks change the words too.
        if last.rawText != last.text && backtrackWindow.take(requestID: last.requestID, at: now) {
            return [.replaceWithRaw(requestID: last.requestID, rawText: last.rawText)]
        }
        return [.pasteAgain(requestID: last.requestID, text: last.text)]
    }

    /// Paste Last keeps working after a relaunch.
    public mutating func restoreLast(_ last: LastDictation) {
        if lastDictation == nil { lastDictation = last }
    }

    private static let busyMessage = "Still finishing the last dictation."
}
