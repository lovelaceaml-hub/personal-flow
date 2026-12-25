#if os(iOS)
import Foundation
import Observation
import PersonalFlowContracts

/// Notetaker's recording, calendar, search and questions. It belongs to the root of the app, so a meeting being
/// recorded, a question being typed and a sheet stay when the person changes places or folds the phone.
@MainActor
@Observable
final class NotetakerModel {
    enum Page: String, CaseIterable, Identifiable {
        case thoughts = "My thoughts", transcript = "Transcript", summary = "Summary"
        var id: String { rawValue }
    }

    /// What the bar says after a meeting ended.
    enum Ending: Equatable {
        case saved(UUID, unreadable: Int)
        /// The recording is complete and waits under Not saved yet.
        case failed(UUID, String)

        var words: String {
            switch self {
            case .saved(_, unreadable: 0): "Meeting saved"
            case .saved(_, let parts): "Meeting saved. \(parts == 1 ? "1 part" : "\(parts) parts") could not be read and stay on this iPhone."
            case .failed(_, let reason): "Not saved yet. The recording is kept. \(reason)"
            }
        }
    }

    unowned let host: SessionHost
    let capture: MeetingCapture
    let calendar: CalendarModel
    var records: RecordsModel { host.records }

    private var pages = NotetakerPages()
    var sheet: NotetakerPages.Sheet? {
        get { pages.open }
        set { pages.open = newValue }
    }
    var page = Page.thoughts
    var title = "" { didSet { if title != oldValue { writeSoon() } } }
    var thoughts = "" { didSet { if thoughts != oldValue { writeSoon() } } }
    /// The others agreed to what the page says at that moment. With a key that arrives later it says something else.
    var hasConsent: Bool {
        get { agreedToLive == sendsLive }
        set { agreedToLive = newValue ? sendsLive : nil }
    }
    private var agreedToLive: Bool?
    /// The transcript appears while a meeting is being recorded, and the sound goes to Deepgram for it.
    var wantsLive: Bool {
        didSet {
            guard wantsLive != oldValue else { return }
            hasConsent = false // The others agreed to something else.
            do { try host.database.setSettings([MeetingLiveTranscript.enabledSetting: wantsLive ? "true" : "false"]) } catch {
                problem = "This choice could not be saved. Check available storage."
            }
        }
    }
    /// Only Deepgram does this, so without its key nothing is sent.
    var sendsLive: Bool { wantsLive && host.config.hasDeepgramKey }
    /// A very short recording was stopped, and the person has not said yet whether it stays.
    var asksToKeep = false
    /// Closing the search keeps its words.
    var searchText = ""
    var problem: String?
    private(set) var ending: Ending?
    private(set) var isStarting = false
    /// The page before a recording is open. It must not come back when a meeting ends.
    private(set) var isPreparing = false
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var ownsMicrophone = false

    init(host: SessionHost) {
        self.host = host
        wantsLive = host.database.getSettingBool(MeetingLiveTranscript.enabledSetting, default: false)
        #if DEBUG
        calendar = CalendarModel(source: SampleCalendar.requested ?? SystemCalendar())
        #else
        calendar = CalendarModel()
        #endif
        capture = MeetingCapture(archive: host.records.archive, coordinator: host.coordinator)
        host.records.beforeMeetingDelete = { [weak capture] id in
            if capture?.isBusy(id) == true { throw RecordsModel.meetingInUse }
        }
    }

    var isRecording: Bool { capture.current != nil }

    // MARK: Recording

    /// Opens the sheet to start a meeting, with the title of a calendar event if one was tapped. While one is
    /// being recorded it opens that.
    func prepare(title: String = "") {
        if isRecording || capture.saving != nil { return sheet = .recording }
        switch host.activity {
        case .recording: return problem = "Finish your note or dictation first. Then you can record a meeting."
        case .processing: return problem = "Your last note is still being transcribed. Try again in a moment."
        case .idle: break
        }
        // A title typed before a note, a dictation or another place came in between is still there.
        let kept = title.isEmpty && pages.isSetAside ? self.title : title
        (self.title, thoughts, page, hasConsent, ending) = (kept, "", .thoughts, false, nil)
        isPreparing = true
        pages.showRecording()
    }

    func start() async {
        guard hasConsent, !isStarting, !isRecording else { return }
        guard host.beginMeetingCapture() else { return problem = "Finish your note or dictation first. Then you can record a meeting." }
        let saidLive = sendsLive
        isStarting = true
        ownsMicrophone = true
        defer { isStarting = false }
        do {
            try await capture.start(title: named, live: saidLive ? host.coordinator.meetingLiveTranscript() : nil)
            isPreparing = false
            pages.meetingStarted()
            write()
        } catch {
            releaseMicrophone()
            problem = error.localizedDescription
        }
    }

    func pauseOrResume() {
        do {
            if capture.state == .recording { capture.pause() } else { try capture.resume() }
        } catch { problem = error.localizedDescription }
    }

    /// Ends the meeting. A very short one is paused first, so nothing is sent before the answer.
    func stop() {
        guard let meeting = capture.current else { return }
        if MeetingPolicy.asksToKeep(seconds: capture.elapsed) {
            capture.pause()
            asksToKeep = true
        } else { save(meeting) }
    }

    func keep() { if let meeting = capture.current { save(meeting) } }

    func save(_ meeting: MeetingRecording) {
        guard capture.saving == nil else { return }
        if meeting === capture.current { write() }
        ending = nil
        capture.finish(meeting)
        releaseMicrophone()
        Task {
            do {
                let unreadable = try await capture.save(meeting)
                await records.reloadMeetings()
                end(.saved(meeting.id, unreadable: unreadable))
            } catch { end(.failed(meeting.id, error.localizedDescription)) }
        }
    }

    /// The person who waited on the page sees the meeting. Otherwise the bar says how it ended and offers what is next.
    private func end(_ result: Ending) {
        ending = result
        guard sheet == .recording else { return }
        if case .saved(let id, unreadable: 0) = result, isListed(id) { openSaved() } else { sheet = nil }
    }

    func discard(_ meeting: MeetingRecording) {
        let wasRecording = meeting === capture.current
        defer {
            if wasRecording {
                writing?.cancel()
                writing = nil
                releaseMicrophone()
                if sheet == .recording { sheet = nil }
            }
        }
        do {
            try capture.discard(meeting)
            if case .failed(meeting.id, _) = ending { ending = nil }
        } catch { problem = error.localizedDescription }
    }

    func retry() {
        guard case .failed(let id, _) = ending else { return }
        capture.refresh()
        guard let meeting = capture.unfinished.first(where: { $0.id == id }) else {
            ending = nil
            return problem = "This recording no longer waits. Look for it under your meetings."
        }
        save(meeting)
    }

    private func isListed(_ id: UUID) -> Bool { records.meetings.contains { $0.id == id } }

    func openSaved() {
        guard case .saved(let id, _) = ending else { return }
        guard let meeting = records.meetings.first(where: { $0.id == id }) else {
            // It was saved while the phone was locked, when the list could not be read.
            Task {
                await records.reloadMeetings()
                if isListed(id) { openSaved() } else { problem = "The meeting is saved but can’t be opened yet. Try again in a moment." }
            }
            return
        }
        ending = nil
        sheet = nil
        host.open(.meeting(meeting))
    }

    func dismissEnding() { ending = nil }

    private func releaseMicrophone() {
        guard ownsMicrophone else { return }
        host.endMeetingCapture()
        ownsMicrophone = false
    }

    // MARK: What was typed

    private var named: String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? "Meeting" : typed
    }

    /// Typed words go to disk at least every second, beside the recording.
    private func writeSoon() {
        guard isRecording, writing == nil else { return }
        writing = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.write()
        }
    }

    func write() {
        writing?.cancel()
        writing = nil
        guard let meeting = capture.current else { return }
        do { try meeting.write(title: named, thoughts: thoughts) } catch { problem = "Your thoughts could not be saved. Check available storage." }
    }

    // MARK: Coming and going

    /// A note or dictation needs the screen, for its timer and Done.
    func makeRoom() { pages.makeRoom(isPreparing: isPreparing) }

    /// Another place is shown, for example from a link or a widget.
    func leave() { pages.leave(isPreparing: isPreparing) }

    /// It is over. The page to start a meeting comes back with its title.
    func comeBack() { if isPreparing { pages.comeBack() } }

    func meetingStopped() { pages.meetingStopped() }

    /// What was saved while the phone was locked could not be read then. Access to the calendar can change in Settings.
    func becameActive() {
        calendar.refresh()
        capture.refresh()
        Task { await records.reloadMeetings() }
    }

    // MARK: Search

    func retry(_ item: HistoryItem) async {
        await records.retry(item)
        // The alert for this is under the search and would never be seen.
        if sheet != nil, let said = records.problem { (records.problem, problem) = (nil, said) }
    }

    // MARK: Opening

    /// Closes the sheet and shows a record in its place.
    func open(_ record: FlowRecord, at passage: UUID? = nil) {
        sheet = nil
        host.open(record)
        if case .meeting(let meeting) = record, let passage { records.open(meeting: meeting.id, at: passage) }
    }

    func open(_ source: AskSource) {
        guard let record = records.record(source) else { return problem = "This record is gone." }
        open(record, at: source.passage)
    }
}
#endif
