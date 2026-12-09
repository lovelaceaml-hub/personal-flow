import Foundation

/// Command Mode's pure heart (PLAN.md Phase 4). No AppKit, no clock, no I/O, no network.
///
/// The gesture, in one paragraph: **hold** Right ⌥ past the hold threshold and Command Mode
/// engages — it reads what is selected, shows the pill, and records the instruction until
/// the key is released. Release *before* the threshold and nothing has happened at all;
/// that press belongs to paste-last, which is a double-tap of the same key.
///
/// Why nothing starts on key-down, unlike dictation. `DictationStateMachine` starts the
/// microphone on the first key-down so that no word is ever lost while it works out which
/// gesture was meant. Command Mode cannot do that: engaging costs a selection read, and the
/// fallback read synthesises ⌘C. Doing that on every tap of Right ⌥ — including both halves
/// of a double-tap he meant as paste-last — would churn the clipboard constantly. The cost
/// of waiting is the first quarter-second of audio, which is empty by construction: the
/// pill is what tells him to start speaking, and it appears at the same moment.
///
/// It is a separate machine from `DictationStateMachine` on purpose. Anthony dictates on
/// this Mac every day; a second flow braided into those 400 lines is a regression risk in
/// the one path that must never break. Mutual exclusion is enforced by `FlowGate`, which
/// the shell consults before forwarding a key-down to either machine.
public enum CommandState: Equatable, Sendable {
    case idle
    /// The key is down and it is not yet known whether this is a hold or a tap. NOTHING has
    /// been read and nothing is recording.
    case pending(since: Timestamp)
    /// Hold confirmed; the selection is being read.
    case capturing(requestID: UUID)
    /// The microphone is live and the selection is in hand.
    case recording(requestID: UUID, selection: String)
    /// The wav is being closed. No POST until it is.
    case finalizing(requestID: UUID, selection: String)
    case sending(requestID: UUID, selection: String)
    /// Terminal. Cleared by an explicit action, never by the next keystroke landing on it.
    case error(DictationError)
}

/// What the overlay pill says. Deliberately tiny — it is a status line, not a UI framework.
public enum CommandPillState: Equatable, Sendable {
    case readingSelection
    case listening
    case working
}

public enum CommandEffect: Equatable, Sendable {
    /// Arm the hold timer; feed `.holdElapsed` when it passes.
    case armHoldTimer(deadline: Timestamp)
    case cancelHoldTimer
    /// Read the selection (Accessibility, then the ⌘C fallback). Report back with
    /// `.selectionCaptured`.
    case captureSelection(requestID: UUID)
    case startRecording(requestID: UUID)
    case armMaxDuration(requestID: UUID, deadline: Timestamp)
    case showPill(CommandPillState)
    case hidePill
    case finalizeRecording(requestID: UUID)
    case submit(requestID: UUID, selection: String)
    case cancelInFlight(requestID: UUID)
    case deleteRecording(requestID: UUID)
    /// Keep the original selection where the menu can hand it back. Emitted the instant it
    /// is read — before the microphone starts, let alone before a model sees it — so it
    /// survives every failure below.
    case rememberOriginal(requestID: UUID, selection: String)
    /// Replace the selection with the rewrite.
    case pasteReplacement(requestID: UUID, text: String)
    /// Put text on the clipboard and say so. Never synthesises a keystroke.
    case copyToClipboard(text: String, message: String)
    case presentError(DictationError)
    case notify(String)
}

public enum CommandEvent: Sendable {
    case keyDown(at: Timestamp)
    case keyUp(at: Timestamp)
    case holdElapsed(at: Timestamp)
    /// The same physical press was consumed by the paste-last double-tap. It cannot also
    /// become a command hold.
    case pasteLastFired(at: Timestamp)
    case selectionCaptured(requestID: UUID, outcome: SelectionOutcome, at: Timestamp)
    case savedTransformChosen(requestID: UUID)
    case triggerUsedInShortcut
    case escPressed(at: Timestamp)
    case audioReady(requestID: UUID, at: Timestamp)
    case audioFailed(requestID: UUID, error: DictationError, at: Timestamp)
    case maxDurationReached(requestID: UUID, at: Timestamp)
    case responseReceived(requestID: UUID, response: CommandResponse, at: Timestamp)
    case requestFailed(requestID: UUID, error: DictationError, at: Timestamp)
    case clearErrorRequested(at: Timestamp)
    case permissionsChanged(PermissionState, at: Timestamp)
}

/// Whether a flow may start, given what the other one is doing.
///
/// Two lines with a name, because "they share one `AudioRecorder` and one microphone" is a
/// real invariant and a comment cannot be tested. The shell asks before forwarding a
/// key-down; neither machine can be talked into starting while the other is busy.
public enum FlowGate {
    public static func mayStartDictation(commandBusy: Bool) -> Bool { !commandBusy }
    public static func mayStartCommand(dictationBusy: Bool) -> Bool { !dictationBusy }

    public static let dictationBusyMessage = "Finish the command first."
    public static let commandBusyMessage = "Finish the dictation first."
}

public struct CommandStateMachine: Sendable {
    public private(set) var state: CommandState = .idle
    public private(set) var permissions: PermissionState
    /// The last selection Command Mode replaced, so the menu can hand it back. Kept from
    /// the moment it is read, whatever happens afterwards.
    public private(set) var lastReplaced: ReplacedSelection?
    public let timing: DictationTiming

    private let makeRequestID: @Sendable () -> UUID

    public struct ReplacedSelection: Equatable, Sendable {
        public let requestID: UUID
        public let text: String
    }

    public init(
        timing: DictationTiming = .default,
        permissions: PermissionState = .unknown,
        makeRequestID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.timing = timing
        self.permissions = permissions
        self.makeRequestID = makeRequestID
    }

    /// True from the moment the hold is confirmed until the flow ends. `pending` is
    /// deliberately NOT busy: nothing has been read, nothing is recording, and a tap that
    /// is about to become paste-last must not block a dictation.
    public var isBusy: Bool {
        switch state {
        case .capturing, .recording, .finalizing, .sending: return true
        case .idle, .pending, .error: return false
        }
    }

    public var currentRequestID: UUID? {
        switch state {
        case .idle, .pending, .error: return nil
        case .capturing(let id): return id
        case .recording(let id, _), .finalizing(let id, _), .sending(let id, _): return id
        }
    }

    @discardableResult
    public mutating func handle(_ event: CommandEvent) -> [CommandEffect] {
        switch event {
        case .keyDown(let now): return keyDown(now)
        case .keyUp(let now): return keyUp(now)
        case .holdElapsed(let now): return holdElapsed(now)
        case .pasteLastFired: return abandonPending()
        case .selectionCaptured(let id, let outcome, let now):
            return selectionCaptured(id, outcome, now)
        case .savedTransformChosen(let id):
            guard case .recording(let current, let selection) = state, current == id else { return [] }
            state = .sending(requestID: id, selection: selection)
            return [.showPill(.working)]
        case .triggerUsedInShortcut:
            switch state {
            case .pending, .capturing, .recording: return escape()
            default: return []
            }
        case .escPressed: return escape()
        case .audioReady(let id, _): return audioReady(id)
        case .audioFailed(let id, let error, _): return audioFailed(id, error)
        case .maxDurationReached(let id, _): return maxDurationReached(id)
        case .responseReceived(let id, let response, _): return responseReceived(id, response)
        case .requestFailed(let id, let error, _): return requestFailed(id, error)
        case .clearErrorRequested: return clearError()
        case .permissionsChanged(let permissions, _):
            self.permissions = permissions
            return []
        }
    }

    // MARK: - The gesture

    private mutating func keyDown(_ now: Timestamp) -> [CommandEffect] {
        switch state {
        case .idle, .error:
            // A new gesture clears a stale error, exactly as dictation's does. Nothing else
            // clears one implicitly.
            state = .pending(since: now)
            return [.armHoldTimer(deadline: now + timing.holdThreshold)]
        case .pending, .capturing, .recording, .finalizing, .sending:
            return []
        }
    }

    private mutating func keyUp(_ now: Timestamp) -> [CommandEffect] {
        switch state {
        case .pending:
            // Released before the threshold: a tap. It belongs to paste-last, and Command
            // Mode never touched anything.
            state = .idle
            return [.cancelHoldTimer]

        case .capturing(let requestID):
            // Let go while the selection was still being read — so he pressed and released
            // over a slow ⌘C rather than holding to speak. There is no instruction.
            state = .idle
            return [
                .hidePill,
                .deleteRecording(requestID: requestID),
                .notify("Hold Right ⌥ while you say what to do with the selected text.")
            ]

        case .recording(let requestID, let selection):
            state = .finalizing(requestID: requestID, selection: selection)
            return [.showPill(.working), .finalizeRecording(requestID: requestID)]

        case .idle, .finalizing, .sending, .error:
            return []
        }
    }

    private mutating func holdElapsed(_ now: Timestamp) -> [CommandEffect] {
        guard case .pending = state else { return [] }
        guard permissions.canDictate else {
            let error = permissions.microphoneGranted
                ? DictationError.accessibilityDenied()
                : DictationError.microphoneDenied()
            state = .error(error)
            return [.presentError(error)]
        }
        let requestID = makeRequestID()
        state = .capturing(requestID: requestID)
        return [.showPill(.readingSelection), .captureSelection(requestID: requestID)]
    }

    /// The press resolved as something else (paste-last). Drop the armed hold.
    private mutating func abandonPending() -> [CommandEffect] {
        guard case .pending = state else { return [] }
        state = .idle
        return [.cancelHoldTimer]
    }

    private mutating func selectionCaptured(
        _ requestID: UUID, _ outcome: SelectionOutcome, _ now: Timestamp
    ) -> [CommandEffect] {
        guard case .capturing(let current) = state, current == requestID else {
            return [] // cancelled or superseded while the read was in flight
        }
        switch outcome {
        case .empty:
            state = .idle
            return [.hidePill, .notify(SelectionCapturePolicy.nothingSelectedMessage)]

        case .refused(let refusal):
            state = .idle
            return [.hidePill, .notify(SelectionCapturePolicy.message(for: refusal))]

        case .text(let selection):
            state = .recording(requestID: requestID, selection: selection)
            return [
                // FIRST, before the microphone is even opened. Everything after this line
                // can fail without his text becoming unrecoverable.
                .rememberOriginal(requestID: requestID, selection: selection),
                .startRecording(requestID: requestID),
                .armMaxDuration(requestID: requestID, deadline: now + timing.maxRecordingSeconds),
                .showPill(.listening)
            ]
        }
    }

    private mutating func maxDurationReached(_ requestID: UUID) -> [CommandEffect] {
        guard case .recording(let current, let selection) = state, current == requestID else {
            return []
        }
        state = .finalizing(requestID: requestID, selection: selection)
        let minutes = Int(timing.maxRecordingSeconds / 60)
        return [
            .showPill(.working),
            .finalizeRecording(requestID: requestID),
            .notify("Reached the \(minutes)-minute limit — sending what was recorded.")
        ]
    }

    private mutating func escape() -> [CommandEffect] {
        switch state {
        case .pending:
            state = .idle
            return [.cancelHoldTimer]

        case .capturing(let requestID):
            state = .idle
            return [.hidePill, .deleteRecording(requestID: requestID)]

        case .recording(let requestID, _):
            state = .idle
            return [.hidePill, .deleteRecording(requestID: requestID)]

        case .finalizing(let requestID, _), .sending(let requestID, _):
            state = .idle
            return [
                .hidePill,
                .cancelInFlight(requestID: requestID),
                .deleteRecording(requestID: requestID)
            ]

        case .idle, .error:
            // Same rule as dictation: an error needs an explicit clear. Esc is pressed for
            // a hundred other reasons and must not wipe the one line explaining a failure.
            return []
        }
    }

    // MARK: - Audio and network

    private mutating func audioReady(_ requestID: UUID) -> [CommandEffect] {
        guard case .finalizing(let current, let selection) = state, current == requestID else {
            if currentRequestID != requestID {
                return [.deleteRecording(requestID: requestID)]
            }
            return []
        }
        state = .sending(requestID: requestID, selection: selection)
        return [.submit(requestID: requestID, selection: selection)]
    }

    private mutating func audioFailed(
        _ requestID: UUID, _ error: DictationError
    ) -> [CommandEffect] {
        guard currentRequestID == requestID else { return [] }
        state = .error(error)
        return [.hidePill, .presentError(error), .deleteRecording(requestID: requestID)]
    }

    private mutating func responseReceived(
        _ requestID: UUID, _ response: CommandResponse
    ) -> [CommandEffect] {
        guard case .sending(let current, _) = state, current == requestID else {
            return [] // STALE — a rewrite for a command that was cancelled must never paste.
        }
        guard response.requestID == requestID else {
            let error = DictationError.staleResponse(requestID: requestID)
            state = .error(error)
            return [.hidePill, .presentError(error)]
        }
        state = .idle
        if response.unchanged {
            // Replacing text with itself costs him an undo step and tells him nothing.
            return [
                .hidePill,
                .deleteRecording(requestID: requestID),
                .notify("Nothing needed changing — your text was left as it was.")
            ]
        }
        return [
            .hidePill,
            .pasteReplacement(requestID: requestID, text: response.rewrittenText),
            .deleteRecording(requestID: requestID)
        ]
    }

    private mutating func requestFailed(
        _ requestID: UUID, _ error: DictationError
    ) -> [CommandEffect] {
        guard case .sending(let current, _) = state, current == requestID else { return [] }
        state = .error(error)
        // No Retry for a command, deliberately. Dictation retries because its audio IS the
        // thing that would be lost. A command's audio is one sentence he can simply say
        // again, and re-running a rewrite against a selection that may have moved is a
        // worse offer than "nothing changed, try again".
        return [.hidePill, .presentError(error), .deleteRecording(requestID: requestID)]
    }

    private mutating func clearError() -> [CommandEffect] {
        guard case .error = state else { return [] }
        state = .idle
        return []
    }

    // MARK: - Menu

    /// Effects for "put the replaced text back on the clipboard".
    ///
    /// Copies rather than pastes, on purpose. ⌘Z in the app he is typing in is the real
    /// undo and it already works, because the rewrite arrived as an ordinary paste. A
    /// second synthesised paste into a document that has moved on since is how you turn a
    /// bad rewrite into two bad edits.
    public func copyReplacedEffects() -> [CommandEffect] {
        guard let lastReplaced else {
            return [.notify("Command Mode hasn't replaced anything yet.")]
        }
        return [.copyToClipboard(
            text: lastReplaced.text,
            message: "The text Command Mode replaced is on the clipboard — press ⌘V to put "
                + "it back. (⌘Z in the app usually undoes it too.)"
        )]
    }

    /// Record what was read. Called by the shell when it carries out `.rememberOriginal`,
    /// so the machine and the shell cannot disagree about what is recoverable.
    public mutating func remember(requestID: UUID, selection: String) {
        lastReplaced = ReplacedSelection(requestID: requestID, text: selection)
    }
}
