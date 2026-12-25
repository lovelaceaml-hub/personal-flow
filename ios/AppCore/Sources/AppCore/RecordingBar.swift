import Foundation
import PersonalFlowContracts

/// What the bar above the tabs shows. One thing at a time, the most urgent first.
enum RecordingBarState: Equatable {
    case hidden
    case recording(seconds: Double)
    /// A keyboard still records, and no keyboard is on screen to stop it.
    case keyboard(seconds: Double)
    case transcribing
    case problem(String)
    case notice(String)
    /// Something was deleted and can still come back.
    case deleted(String)

    init(isRecording: Bool, isTranscribing: Bool, seconds: Double, problem: String?, notice: String?, deleted: String? = nil,
         keyboardSeconds: Double? = nil) {
        if isRecording { self = .recording(seconds: seconds) }
        else if let keyboardSeconds { self = .keyboard(seconds: keyboardSeconds) }
        else if isTranscribing { self = .transcribing }
        // Undo goes away by itself and a problem waits, so Undo comes first.
        else if let deleted { self = .deleted(deleted) }
        else if let problem { self = .problem(problem) }
        else if let notice { self = .notice(notice) }
        else { self = .hidden }
    }

    static func timer(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

/// What the bar has to say when nothing is being recorded. Each message knows its recording, because a
/// newer note can finish while an earlier one is still being tried again.
struct RecordingMessages: Equatable {
    struct Message: Equatable {
        var text: String
        var recordingID: String?
    }

    static let cancelled = "Cancelled. Kept in Today."

    private(set) var problem: Message?
    private(set) var notice: Message?

    mutating func showProblem(_ text: String, recordingID: String? = nil) { problem = Message(text: text, recordingID: recordingID) }
    /// There is one place for a notice. What is said later about the same recording comes below, so it does not hide
    /// why the recording ended by itself. `reason` is that, for when another recording took the place meanwhile.
    mutating func showNotice(_ text: String, after reason: String? = nil, recordingID: String? = nil) {
        let before = recordingID != nil && notice?.recordingID == recordingID ? notice?.text : reason
        notice = Message(text: [before, text].compactMap(\.self).joined(separator: "\n"), recordingID: recordingID)
    }

    /// What was said about the last try is over. What comes from now on belongs to the new one.
    mutating func retrying(_ id: String) { if notice?.recordingID == id { notice = nil } }

    /// The result of a Retry. It replaces only what the bar says about that recording.
    mutating func retried(_ id: String, stillFailing reason: String?) {
        if problem?.recordingID == id { problem = reason.map { Message(text: $0, recordingID: id) } }
    }

    /// Closes the message on screen, so one that was waiting behind it is still seen.
    mutating func dismiss() {
        guard let shown = problem else { notice = nil; return }
        problem = nil
        if let id = shown.recordingID, notice?.recordingID == id { notice = nil }
    }

    mutating func clear() { self = RecordingMessages() }
    mutating func clearNotice(_ text: String) { if notice?.text == text { notice = nil } }

    /// The recording to try again, when the problem has one that is still saved.
    func retryID(in history: [HistoryItem]) -> String? {
        guard let id = problem?.recordingID else { return nil }
        return history.first { $0.id == id && $0.canRetry }?.id
    }
}

#if os(iOS)
import SwiftUI
import UIKit

extension View {
    /// Puts the recording bar above the tab bar for a whole tab, including every page pushed in it.
    func recordingBar(_ host: SessionHost, isShown: Bool = true) -> some View {
        modifier(RecordingBarInset(host: host, isShown: isShown))
    }
}

private struct RecordingBarInset: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let host: SessionHost
    let isShown: Bool

    private var state: RecordingBarState {
        guard isShown else { return .hidden }
        #if DEBUG
        if let sample = RecordingBarPreview.state { return sample }
        #endif
        return RecordingBarState(isRecording: host.activity == .recording && !host.isDictating, isTranscribing: host.activity == .processing,
                                 seconds: host.recordedSeconds, problem: host.messages.problem?.text, notice: host.messages.notice?.text,
                                 deleted: host.records.pendingDelete?.message, keyboardSeconds: host.keyboardSeconds)
    }

    func body(content: Content) -> some View {
        let state = state
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // A meeting and a dictation never record at once, but one can still be saved while the other runs.
                if isShown { MeetingBar(notetaker: host.notetaker) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if state != .hidden {
                    RecordingBar(host: host, state: state)
                        .padding(.horizontal, 16) // In line with the cards.
                        .padding(.vertical, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: state == .hidden)
    }
}

private struct Shown: Equatable {
    let state: RecordingBarState
    let deleted: String?
}

private struct RecordingBar: View {
    @Environment(\.openURL) private var openURL
    let host: SessionHost
    let state: RecordingBarState
    @State private var retryingID: String?

    var body: some View {
        Group {
            if hasMainAction {
                // Side by side when everything fits on one line, stacked for sentences and large text.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        status
                        Spacer(minLength: 0)
                        actions
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        status.padding(.top, 8)
                        HStack(spacing: 8) { actions }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    status
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        // The tint keeps the words readable over a colored button or a page of text.
        .glassEffect(.regular.tint(Color(.secondarySystemGroupedBackground).opacity(0.75)), in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.separator) }
        // The bar covers the page, so like the tab bar it stops growing before it hides what is under it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        // A second delete says the same words, and is news all the same.
        .onChange(of: Shown(state: state, deleted: host.records.pendingDelete?.id), initial: true) { _, next in
            switch next.state {
            case .problem(let text), .notice(let text), .deleted(let text): AccessibilityNotification.Announcement(text).post()
            case .hidden, .recording, .keyboard, .transcribing: break
            }
        }
    }

    private var hasMainAction: Bool {
        switch state {
        case .recording, .keyboard, .deleted: true
        case .problem(let text): text == SessionHost.microphoneOff || retryID != nil
        case .hidden, .transcribing, .notice: false
        }
    }

    private var retryID: String? { host.messages.retryID(in: host.records.history) }

    @ViewBuilder private var status: some View {
        switch state {
        case .hidden:
            EmptyView()
        case .recording(let seconds):
            listening("Recording note", seconds)
        case .keyboard(let seconds):
            listening("Keyboard is listening", seconds)
        case .transcribing:
            HStack(spacing: 8) {
                ProgressView()
                Text("Transcribing note").font(.subheadline.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        case .problem(let text):
            message(text, symbol: "exclamationmark.triangle.fill", style: FlowTheme.attention)
        case .notice(let text):
            message(text, symbol: "info.circle", style: .secondary)
        case .deleted(let text):
            message(text, symbol: "trash", style: .secondary)
        }
    }

    private func listening(_ text: String, _ seconds: Double) -> some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.semibold))
            Text(RecordingBarState.timer(seconds)).font(.subheadline.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func message(_ text: String, symbol: String, style: some ShapeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(style).accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var actions: some View {
        switch state {
        case .hidden, .transcribing:
            EmptyView()
        case .recording:
            closeButton("Cancel recording") { host.cancelQuickNote() }
            NoteStyleMenu(host: host)
            Button { host.finishQuickNote() } label: {
                Text("Done").fontWeight(.semibold).frame(minWidth: 44, minHeight: 30)
            }
            .flowProminent()
        case .keyboard:
            Button { host.stopContinuousDictation() } label: {
                Text("Stop").fontWeight(.semibold).frame(minWidth: 44, minHeight: 30)
            }
            .flowProminent()
        case .problem(let text):
            if let retryingID, host.messages.problem?.recordingID == retryingID {
                ProgressView().frame(width: 44, height: 44).accessibilityLabel("Trying again")
            } else {
                if text == SessionHost.microphoneOff {
                    fix("Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if let id = retryID {
                    fix("Retry") {
                        retryingID = id
                        Task {
                            await host.retryFromBar(id: id)
                            retryingID = nil
                        }
                    }
                }
                closeButton("Dismiss") { host.dismissMessage() }
            }
        case .notice:
            closeButton("Dismiss") { host.dismissMessage() }
        case .deleted:
            fix("Undo") { host.records.undoDelete() }
        }
    }

    private func fix(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).frame(minHeight: 30)
        }
        .buttonStyle(.bordered)
        .fixedSize()
    }

    private func closeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }
}

#if DEBUG
/// Shows the bar without a microphone, for screenshots: `-pfRecordingBar recording`.
private enum RecordingBarPreview {
    static let state: RecordingBarState? = switch UserDefaults.standard.string(forKey: "pfRecordingBar") {
    case "recording": .recording(seconds: 74)
    case "transcribing": .transcribing
    case "cancelled": .notice(RecordingMessages.cancelled)
    default: nil
    }
}
#endif
#endif
