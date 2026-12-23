import Foundation
import PersonalFlowContracts

/// What the bar above the tabs shows. One thing at a time, the most urgent first.
enum RecordingBarState: Equatable {
    case hidden
    case recording(seconds: Double)
    case transcribing
    case problem(String)
    case notice(String)

    init(isRecording: Bool, isTranscribing: Bool, seconds: Double, problem: String?, notice: String?) {
        if isRecording { self = .recording(seconds: seconds) }
        else if isTranscribing { self = .transcribing }
        else if let problem { self = .problem(problem) }
        else if let notice { self = .notice(notice) }
        else { self = .hidden }
    }

    /// The saved recording a problem is about, so the bar can offer Retry.
    static func retryID(for problem: String, in history: [HistoryItem]) -> String? {
        history.first { $0.canRetry && $0.errorMessage == problem }?.id
    }

    static func timer(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

#if os(iOS)
import SwiftUI
import UIKit

extension View {
    /// Puts the recording bar above the tab bar for a whole tab, including every page pushed in it.
    func recordingBar(_ host: SessionHost) -> some View {
        modifier(RecordingBarInset(host: host))
    }
}

private struct RecordingBarInset: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let host: SessionHost

    private var state: RecordingBarState {
        #if DEBUG
        if let sample = RecordingBarPreview.state { return sample }
        #endif
        return RecordingBarState(isRecording: host.activity == .recording, isTranscribing: host.activity == .processing,
                                 seconds: host.recordedSeconds, problem: host.lastError, notice: host.statusMessage)
    }

    func body(content: Content) -> some View {
        let state = state
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if state != .hidden {
                    RecordingBar(host: host, state: state)
                        // Keeps the bar on one side of the hinge when the Duo is open on its side.
                        .frame(maxWidth: 440)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .scenePadding(.horizontal)
                        .padding(.vertical, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: state == .hidden)
    }
}

private struct RecordingBar: View {
    @Environment(\.openURL) private var openURL
    let host: SessionHost
    let state: RecordingBarState
    @State private var retrying = false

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
        .onChange(of: state, initial: true) { _, next in
            if case .problem(let text) = next { AccessibilityNotification.Announcement(text).post() }
        }
    }

    private var hasMainAction: Bool {
        switch state {
        case .recording: true
        case .problem(let text): text == SessionHost.microphoneOff || retryID(text) != nil
        case .hidden, .transcribing, .notice: false
        }
    }

    private func retryID(_ problem: String) -> String? {
        RecordingBarState.retryID(for: problem, in: host.history)
    }

    @ViewBuilder private var status: some View {
        switch state {
        case .hidden:
            EmptyView()
        case .recording(let seconds):
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 8, height: 8).accessibilityHidden(true)
                Text("Recording note").font(.subheadline.weight(.semibold))
                Text(RecordingBarState.timer(seconds)).font(.subheadline.monospacedDigit())
            }
            .accessibilityElement(children: .combine)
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
        }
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
            Button { host.finishQuickNote() } label: {
                Text("Done").fontWeight(.semibold).frame(minWidth: 44, minHeight: 30)
            }
            .flowProminent()
        case .problem(let text):
            if retrying {
                ProgressView().frame(width: 44, height: 44).accessibilityLabel("Trying again")
            } else {
                if text == SessionHost.microphoneOff {
                    fix("Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if let id = retryID(text) {
                    fix("Retry") {
                        retrying = true
                        Task {
                            host.showProblem(await host.retryRecording(id: id))
                            retrying = false
                        }
                    }
                }
                closeButton("Dismiss") { host.showProblem(nil) }
            }
        case .notice:
            closeButton("Dismiss") { host.showProblem(nil) }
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
    default: nil
    }
}
#endif
#endif
