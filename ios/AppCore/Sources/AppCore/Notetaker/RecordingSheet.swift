#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// A meeting from the question whether everyone agreed until it is saved. Pulled down it goes on as a small bar.
struct RecordingSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var notetaker: NotetakerModel
    @State private var confirmsDiscard = false
    @FocusState private var typing: Field?

    private enum Field { case title, thoughts }
    private var capture: MeetingCapture { notetaker.capture }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if notetaker.isRecording || capture.saving != nil { meeting } else if notetaker.isPreparing { start }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .background(Color(.systemBackground))
        .presentationDragIndicator(.visible)
        .asksToKeep(notetaker, isHere: true)
        .confirmationDialog("Discard this recording?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard recording", role: .destructive) { if let meeting = capture.current { notetaker.discard(meeting) } }
        } message: { Text("The recorded audio and your thoughts will be permanently removed.") }
        .onDisappear { notetaker.write() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Meeting title", text: $notetaker.title, axis: .vertical)
                    .font(.title2.bold())
                    .lineLimit(1...3)
                    .focused($typing, equals: .title)
                    .submitLabel(.done)
                    .disabled(capture.saving != nil)
                Text(FlowWords.moment(capture.current?.journal.record.startedAt ?? Date())).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if notetaker.isRecording {
                Menu {
                    Button("Discard recording", systemImage: "trash", role: .destructive) { confirmsDiscard = true }
                } label: { symbol("ellipsis") }
                .accessibilityLabel("More")
            }
            Button { notetaker.sheet = nil } label: { symbol(notetaker.isRecording ? "chevron.down" : "xmark") }
                .accessibilityLabel(notetaker.isRecording ? "Make small" : "Close")
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.body.weight(.medium)).foregroundStyle(Color.secondary).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    // MARK: Before

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Transcript while recording", isOn: $notetaker.wantsLive).frame(minHeight: 44)
                    .disabled(!notetaker.wantsLive && !notetaker.host.config.hasDeepgramKey)
                Text((notetaker.host.config.hasDeepgramKey ? "" : notetaker.host.isFamilyPhone ? "Scan the family code in Settings first. " : "Add a Deepgram key in Settings first. ") + "The sound of the meeting, with everyone’s voices, goes to Deepgram while you record. This costs about 30 US cents an hour, on top of the transcript after you stop. Deepgram is asked not to keep it or learn from it.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Everyone has agreed to recording", isOn: $notetaker.hasConsent).frame(minHeight: 44)
                    .padding(.top, 8)
                Text(notetaker.sendsLive
                     ? "Tell the others what will be recorded, and that the sound goes to Deepgram during the meeting. When you stop, the recording on this iPhone goes to your transcription service, and is deleted here once the transcript is saved."
                     : "Tell the others what will be recorded. The recording stays on this iPhone until you stop. Then its audio goes to your transcription service, and is deleted here once the transcript is saved.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: During

    private var meeting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Show", selection: $notetaker.page) {
                ForEach(NotetakerModel.Page.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            if let explanation = capture.explanation {
                Text(explanation).font(.callout).foregroundStyle(FlowTheme.attention).padding(.horizontal, 20)
            }
            switch notetaker.page {
            case .thoughts: thoughts
            case .transcript:
                if let live = capture.live { LiveTranscriptPage(live: live, isSaving: capture.saving != nil) } else { waiting("The transcript comes when you stop", "text.quote", "Until then nothing is sent. Every word is being recorded on this iPhone.") }
            case .summary: waiting("The summary comes when you stop", "list.bullet", "Decisions and action items are picked out on this iPhone. An AI summary is made only when you ask for one.")
            }
        }
    }

    private var thoughts: some View {
        TextEditor(text: $notetaker.thoughts)
            .focused($typing, equals: .thoughts)
            .scrollContentBackground(.hidden)
            .disabled(capture.saving != nil)
            .overlay(alignment: .topLeading) {
                if notetaker.thoughts.isEmpty {
                    Text("Write what matters to you").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("My thoughts")
            .padding(.horizontal, 15)
    }

    private func waiting(_ title: String, _ symbol: String, _ words: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol).font(.headline)
                Text(words).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Bottom

    @ViewBuilder private var bottom: some View {
        Group {
            if capture.saving != nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Saving the transcript. You can close this.").frame(maxWidth: .infinity, alignment: .leading)
                }
                .pill()
            } else if notetaker.isRecording {
                RecordingControls(notetaker: notetaker).pill()
            } else if notetaker.isPreparing {
                Button { Task { await notetaker.start() } } label: {
                    Label("Start recording", systemImage: "mic.fill").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 36)
                }
                .flowProminent()
                .buttonBorderShape(.capsule)
                .disabled(!notetaker.hasConsent || notetaker.isStarting)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }
}

/// What was heard so far. A preview: the transcript that is saved comes from the recording.
private struct LiveTranscriptPage: View {
    let live: MeetingLiveTranscript
    let isSaving: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(status).font(.footnote).foregroundStyle(needsAttention ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
                if maySend {
                    Button { live.stop() } label: { Text("Stop sending").frame(minHeight: 30) }.buttonStyle(.bordered)
                        .accessibilityHint("Ends the preview. The recording goes on.")
                }
            }
            .padding(.horizontal, 20)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(live.words.lines) { line in
                        switch line.content {
                        case .words(let words): row(words, at: line.start)
                        case .missing(let end): Text(missing(from: line.start, until: end)).font(.footnote).foregroundStyle(FlowTheme.attention)
                        }
                    }
                    if !live.words.current.isEmpty { Text(live.words.current).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
        }
    }

    private func row(_ words: String, at start: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(RecordingBarState.timer(start)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            Text(words)
        }
        .accessibilityElement(children: .combine)
    }

    private func missing(from start: TimeInterval, until end: TimeInterval?) -> String {
        let gap = end.map { "from \(RecordingBarState.timer(start)) to \(RecordingBarState.timer($0))" } ?? "since \(RecordingBarState.timer(start))"
        return "No connection \(gap). The final transcript has these words."
    }

    private var maySend: Bool {
        switch live.status {
        case .connecting, .listening, .paused, .noConnection: !isSaving
        case .refused, .ended, .stopped: false
        }
    }

    private var needsAttention: Bool { !isSaving && (live.status == .noConnection || live.status == .refused) }

    private var status: String {
        if isSaving { return "Preview. The transcript from the recording is on its way." }
        return switch live.status {
        case .connecting: "Connecting. The sound goes to Deepgram as soon as there is a connection."
        case .listening: live.words.lines.isEmpty && live.words.current.isEmpty ? "Listening. The words appear here." : "Preview. The final transcript comes when you stop."
        case .paused: "Paused. Nothing is sent."
        case .noConnection: "No connection, or Low Data Mode is on. The recording goes on, and the missing words come when you stop."
        case .refused: "Deepgram refused the connection. Check its key in Settings and your credit at Deepgram. The recording goes on, and the transcript comes when you stop."
        case .ended: "This preview ends after \(MeetingLiveTranscript.maxHours) hours to limit its cost. The recording goes on, and the transcript comes when you stop."
        case .stopped: "You ended the preview. No more sound is sent while you record, and the transcript comes when you stop."
        }
    }
}

/// Level, time, pause and one stop button: the same in the sheet and in the bar.
struct RecordingControls: View {
    @Bindable var notetaker: NotetakerModel
    /// In the bar, for VoiceOver. Everyone else taps the bar.
    var open: (() -> Void)?
    private var capture: MeetingCapture { notetaker.capture }
    private var isOn: Bool { capture.state == .recording }

    var body: some View {
        HStack(spacing: 10) {
            LevelBars(level: isOn ? capture.level : 0)
            VStack(alignment: .leading, spacing: 0) {
                Text(RecordingBarState.timer(capture.elapsed)).font(.body.monospacedDigit().weight(.semibold))
                Text(isOn ? "Recording" : "Paused").font(.footnote)
                    .foregroundStyle(capture.state == .interrupted ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityActions { if let open { Button("Open meeting", action: open) } }
            Button { notetaker.pauseOrResume() } label: {
                Image(systemName: isOn ? "pause.fill" : "play.fill").font(.title3).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(isOn ? "Pause" : "Resume")
            Button { notetaker.stop() } label: {
                Image(systemName: "stop.fill").foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44).background(FlowTheme.deleteSwipe, in: Circle())
            }
            .accessibilityLabel("Stop and save")
        }
        .buttonStyle(.plain)
    }
}

private struct LevelBars: View {
    let level: Float
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.4]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Self.shape.indices, id: \.self) { index in
                Capsule().fill(.tint).frame(width: 3, height: 5 + 19 * CGFloat(level) * Self.shape[index])
            }
        }
        .frame(width: 28, height: 26)
        .animation(.linear(duration: 0.2), value: level)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The question after a very short recording. Once in the sheet and once at the root for the bar, because
    /// every place has a bar and only one may ask.
    func asksToKeep(_ notetaker: NotetakerModel, isHere: Bool) -> some View {
        confirmationDialog("Keep this recording?", isPresented: Binding(
            get: { isHere && notetaker.asksToKeep }, set: { if !$0 { notetaker.asksToKeep = false } }
        ), titleVisibility: .visible) {
            Button("Keep") { notetaker.keep() }
            Button("Discard", role: .destructive) { if let meeting = notetaker.capture.current { notetaker.discard(meeting) } }
            // Not the cancel button: closing the question leaves the meeting paused and the microphone off.
            Button("Continue recording") { notetaker.pauseOrResume() }
        } message: { Text("It is only \(Duration.seconds(Int(notetaker.capture.elapsed)).formatted(.units(allowed: [.seconds], width: .wide))) long.") }
    }

    fileprivate func pill() -> some View {
        padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
            .frame(minHeight: 56)
            .background(Color(.secondarySystemBackground), in: Capsule())
    }
}

/// The meeting while its sheet is closed: running, being saved, saved, or waiting for another try.
struct MeetingBar: View {
    @Bindable var notetaker: NotetakerModel
    private var capture: MeetingCapture { notetaker.capture }

    var isShown: Bool { notetaker.isRecording || capture.saving != nil || notetaker.ending != nil }

    var body: some View {
        if isShown {
            content
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
                .frame(minHeight: 56)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.separator, lineWidth: 0.5))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var content: some View {
        if notetaker.isRecording {
            RecordingControls(notetaker: notetaker) { notetaker.sheet = .recording }
                .contentShape(Capsule())
                .onTapGesture { notetaker.sheet = .recording }
        } else if capture.saving != nil {
            HStack(spacing: 10) {
                ProgressView()
                Text("Saving the meeting").frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let ending = notetaker.ending {
            if case .failed = ending {
                message(ending.words, action: "Retry") { notetaker.retry() }
            } else {
                message(ending.words, action: "Open") { notetaker.openSaved() }
            }
        }
    }

    private func message(_ words: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(words).font(.subheadline).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: perform) { Text(action).frame(minHeight: 30) }.buttonStyle(.bordered)
            Button { notetaker.dismissEnding() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close message")
        }
    }
}
#endif
