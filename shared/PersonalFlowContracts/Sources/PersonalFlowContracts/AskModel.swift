import Foundation
import Observation

/// One question and what came back.
public struct AskTurn: Codable, Equatable, Sendable, Identifiable {
    public enum Outcome: Codable, Equatable, Sendable {
        case answered
        /// Nothing in the records answers it.
        case nothingFound
        /// The person wanted only the matching records. Nothing was sent.
        case matches
        /// The service did not answer. The records that match are listed instead, with the reason.
        case notAsked(String)
        /// A record it rests on is gone, so its words went too.
        case removed
    }

    public let id: UUID
    public let question: String
    public let date: Date
    public fileprivate(set) var answer = ""
    public fileprivate(set) var sources: [AskSource] = []
    public fileprivate(set) var outcome: Outcome
    /// Every record that was read for it, also those the answer does not name.
    fileprivate(set) var read: Set<String> = []

    init(question: String, date: Date = Date(), answer: String = "", sources: [AskSource] = [], outcome: Outcome, read: Set<String> = []) {
        id = UUID()
        self.question = question
        self.date = date
        self.answer = answer
        self.sources = sources
        self.outcome = outcome
        self.read = read
    }
}

public struct AskConversation: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public fileprivate(set) var turns: [AskTurn]

    init(turns: [AskTurn] = []) {
        id = UUID()
        self.turns = turns
    }

    public var title: String { turns.first?.question ?? "New conversation" }
    public var date: Date { turns.last?.date ?? .distantPast }
}

/// Conversations on this device, one protected file each. They take no part in sync or backup.
struct AskStore: Sendable {
    let folder: URL

    init(directory: URL) { folder = directory.appendingPathComponent("Questions", isDirectory: true) }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString).appendingPathExtension("json") }

    /// Every conversation that is not known yet. While the phone is locked the files cannot be opened, and then
    /// it is not complete. A damaged file stays on disk and does not count.
    func load(except known: Set<UUID>) -> (found: [AskConversation], isComplete: Bool) {
        guard FileManager.default.fileExists(atPath: folder.path) else { return ([], true) }
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return ([], false) }
        var found: [AskConversation] = [], isComplete = true
        for url in files where url.pathExtension == "json" {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), known.contains(id) { continue }
            guard let data = try? Data(contentsOf: url) else { isComplete = false; continue }
            if let conversation = try? JSONDecoder().decode(AskConversation.self, from: data) { found.append(conversation) }
        }
        return (found, isComplete)
    }

    func save(_ conversation: AskConversation) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        try JSONEncoder().encode(conversation).write(to: file(conversation.id), options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    func delete(_ id: UUID) throws {
        if FileManager.default.fileExists(atPath: file(id).path) { try FileManager.default.removeItem(at: file(id)) }
    }
}

/// Ask AI: the conversation on screen and the ones before it. It outlives its page, so closing it or folding
/// the phone loses neither a question being typed nor an answer on its way.
@MainActor
@Observable
public final class AskModel {
    /// A question with the passages found for it, waiting for the person's yes to send them.
    public struct Request: Equatable, Sendable {
        public let question: String
        let passages: [RecordPassage]
        let earlier: [AskTurn]

        /// "4 passages from 2 meetings and 1 note", so the person knows what leaves the device.
        public var summary: String {
            let records = AskModel.sources(passages)
            let kinds: [(AskSource.Kind, String)] = [(.meeting, "meeting"), (.dictation, "dictation"), (.note, "note")]
            let parts = kinds.compactMap { kind, name -> String? in
                let count = records.count { $0.kind == kind }
                return count == 0 ? nil : "\(count) \(name)\(count == 1 ? "" : "s")"
            }
            return "\(passages.count) passage\(passages.count == 1 ? "" : "s") from " + parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        }

        /// Everything that is sent, for the question before it goes.
        public var contents: String {
            let before = switch earlier.count {
            case 0: ""
            case 1: ", with the question and answer before it,"
            default: ", with the \(earlier.count) questions and answers before it,"
            }
            // What the person typed during a meeting is a passage of its own.
            let thoughts = passages.contains { $0.source.kind == .meeting && $0.source.passage == nil } ? ", your own thoughts included" : ""
            return "Your question\(before) and \(summary)\(thoughts), with titles and dates,"
        }

        /// The records behind it, those of earlier answers included.
        var read: Set<String> { Set(passages.map(\.source.id)).union(earlier.flatMap(\.read)) }
    }

    public private(set) var conversations: [AskConversation] = []
    public private(set) var current = AskConversation()
    public var draft = ""
    /// The question being worked on.
    public private(set) var asking: String?
    public private(set) var request: Request?
    public private(set) var problem: String?

    /// Off until the person turns it on, on each device. Then dictations and notes are read as well as meetings.
    public var readsAll = false {
        didSet { if readsAll != oldValue { defaults?.set(readsAll, forKey: Self.readsAllKey) } }
    }
    /// What may be sent to the AI service, after the person's yes to each question.
    private var kinds: Set<AskSource.Kind> { readsAll ? [.meeting, .dictation, .note] : [.meeting] }

    typealias Answerer = @Sendable (String, [RecordPassage], [(question: String, answer: String)], CloudConfig) async throws -> RecordAnswerer.Reply

    /// Questions that need no topic. Each reads the last two weeks or the time it names.
    public static let ready = ["What do I still have to do?", "Recap this week", "What did we decide lately?"]
    private static let readsAllKey = "ask_reads_dictations_and_notes"
    /// How many earlier answers a follow-up question takes along.
    private static let remembered = 3
    /// How many matching passages are listed when there is no answer.
    private nonisolated static let listed = 10

    @ObservationIgnored private unowned let records: RecordsModel
    @ObservationIgnored private let store: AskStore
    @ObservationIgnored private let answerer: Answerer
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hasReadAll = false

    convenience init(records: RecordsModel) {
        self.init(records: records, directory: records.archive.directory, defaults: .standard) {
            try await RecordAnswerer.ask($0, passages: $1, earlier: $2, config: $3)
        }
    }

    init(records: RecordsModel, directory: URL, defaults: UserDefaults?, answerer: @escaping Answerer) {
        self.records = records
        self.answerer = answerer
        self.defaults = defaults
        store = AskStore(directory: directory)
        readsAll = defaults?.bool(forKey: Self.readsAllKey) ?? false
        load()
    }

    /// Adds what could not be read before. What is here already is newer than its file.
    private func load() {
        guard !hasReadAll else { return }
        let (found, isComplete) = store.load(except: Set(conversations.map(\.id)))
        hasReadAll = isComplete
        if !found.isEmpty { conversations = (conversations + found).sorted { $0.date > $1.date } }
    }

    public static func canAsk(_ config: CloudConfig) -> Bool { config.hasAnthropicKey || config.hasASRKey }

    /// Who gets the question, as the keys on this device decide it.
    public static func service(_ config: CloudConfig) -> String {
        guard config.hasAnthropicKey else { return "OpenAI" }
        return config.hasASRKey ? "Claude (Anthropic), or to OpenAI if Claude does not answer" : "Claude (Anthropic)"
    }

    // MARK: Conversations

    public func startOver() { open(AskConversation()) }

    public func open(_ conversation: AskConversation) {
        guard asking == nil else { return }
        current = conversation
        problem = nil
    }

    public func delete(_ conversation: AskConversation) {
        do {
            try store.delete(conversation.id)
            conversations.removeAll { $0.id == conversation.id }
            if current.id == conversation.id {
                stop()
                startOver()
            }
        } catch { problem = "The conversation could not be deleted. Try again." }
    }

    // MARK: Asking

    /// Looks for the passages on this device. What is found then waits in `request`.
    public func send(_ text: String, config: CloudConfig) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, asking == nil else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines) == question { draft = "" }
        work = Task { await find(question, config: config) }
    }

    /// The person's yes: the question and its passages go to the service.
    public func confirm(_ request: Request, config: CloudConfig) {
        take(request)
        work = Task { await ask(request, config: config) }
    }

    /// Lists what was found and sends nothing.
    public func showMatches(_ request: Request) {
        take(request)
        finish(AskTurn(question: request.question, sources: Self.matches(request.passages), outcome: .matches,
                       read: Set(request.passages.map(\.source.id))))
    }

    /// The dialog may already have closed, and closing puts the question back into the field.
    private func take(_ request: Request) {
        (self.request, asking) = (nil, request.question)
        if draft == request.question { draft = "" }
    }

    /// Stops, and puts the question back into the field.
    public func stop() {
        work?.cancel()
        if let asking, draft.isEmpty { draft = asking }
        (asking, request) = (nil, nil)
    }

    func find(_ question: String, config: CloudConfig) async {
        asking = question
        problem = nil
        await forgetMissing()
        guard !Task.isCancelled else { return }
        let database = records.database, meetings = records.meetingRecords, hidden = records.pendingDelete?.recordID, kinds = kinds
        let asked = current.turns.map(\.question)
        let passages = await Task.detached {
            let known = AskRecords(meetings: kinds.contains(.meeting) ? meetings : [],
                                   notes: kinds.contains(.note) ? database.listNotes().filter { .note($0.id) != hidden } : [],
                                   dictations: kinds.contains(.dictation) ? database.listHistory(limit: 5_000).filter { .dictation($0.id) != hidden } : [])
            return RecordFinder.passages(for: question, earlier: asked, in: known)
        }.value
        guard !Task.isCancelled else { return }
        guard !passages.isEmpty else { return finish(AskTurn(question: question, outcome: .nothingFound)) }
        guard Self.canAsk(config) else {
            return finish(AskTurn(question: question, sources: Self.matches(passages),
                                  outcome: .notAsked("Add an Anthropic or OpenAI key in Settings to get an answer."), read: Set(passages.map(\.source.id))))
        }
        request = Request(question: question, passages: passages,
                          earlier: Array(current.turns.filter { turn in
                              // An answer from dictations or notes stays here once they are switched off.
                              turn.outcome == .answered && turn.read.allSatisfy { id in kinds.contains { id.hasPrefix($0.rawValue + " ") } }
                          }.suffix(Self.remembered)))
    }

    func ask(_ request: Request, config: CloudConfig) async {
        self.request = nil
        let question = request.question, passages = request.passages
        // Something may have been deleted while the person read the question.
        let present = await known()
        guard !Task.isCancelled else { return }
        guard request.read.isSubset(of: present) else {
            finish(AskTurn(question: question, outcome: .removed))
            return await forgetMissing()
        }
        do {
            let reply = try await answerer(question, passages, request.earlier.map { ($0.question, $0.answer) }, config)
            let known = await known()
            guard !Task.isCancelled else { return }
            guard request.read.isSubset(of: known) else { return finish(AskTurn(question: question, outcome: .removed)) }
            finish(reply.used.isEmpty ? AskTurn(question: question, outcome: .nothingFound)
                   : AskTurn(question: question, answer: reply.text, sources: Self.sources(reply.used.map { passages[$0] }),
                             outcome: .answered, read: request.read))
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            finish(AskTurn(question: question, sources: Self.matches(passages), outcome: .notAsked(Self.reason(error)), read: Set(passages.map(\.source.id))))
            // What was found may have been deleted while the service was asked.
            await forgetMissing()
        }
    }

    private static func reason(_ error: any Error) -> String {
        guard let cloud = error as? CloudError else { return error.localizedDescription }
        return cloud.code == "network_unreachable" ? "No connection to the AI service, so there is no answer. Ask again when you are online." : cloud.message
    }

    /// One line for each record, at the first passage used.
    private nonisolated static func sources(_ passages: [RecordPassage]) -> [AskSource] {
        var seen = Set<String>()
        return passages.filter { seen.insert($0.source.id).inserted }.map { passage in
            var source = passage.source
            source.quote = String(passage.text.prefix(160))
            return source
        }
    }

    /// The passages that fit best, without the neighbors that only came along. Each opens where it was said.
    private nonisolated static func matches(_ passages: [RecordPassage]) -> [AskSource] {
        var seen = Set<String>()
        return Array(passages.filter { $0.rank != nil }.sorted { $0.rank! < $1.rank! }.map { passage in
            var source = passage.source
            source.quote = String(passage.text.prefix(160))
            return source
        }.filter { seen.insert($0.place).inserted }.prefix(listed))
    }

    private func finish(_ turn: AskTurn) {
        (asking, request) = (nil, nil)
        current.turns.append(turn)
        conversations.removeAll { $0.id == current.id }
        conversations.insert(current, at: 0)
        save(current)
    }

    private func save(_ conversation: AskConversation) {
        do { try store.save(conversation) } catch { problem = "This conversation could not be saved. Check available storage." }
    }

    private func known() async -> Set<String> {
        let database = records.database, meetings = records.meetingRecords
        return await Task.detached {
            AskRecords.ids(meetings: meetings, notes: database.listNotes(), dictations: database.listHistory(limit: 100_000))
        }.value
    }

    /// Nothing quoted from a record outlives it, whether it was deleted or its days are over. It runs when Ask AI
    /// opens and when the app comes back, and first reads the conversations a locked phone kept back.
    public func forgetMissing() async {
        load()
        guard records.meetingsLoaded, records.meetingsProblem == nil, conversations.contains(where: { $0.turns.contains { !$0.read.isEmpty } }) else { return }
        let known = await known()
        for index in conversations.indices {
            var conversation = conversations[index]
            for turn in conversation.turns.indices where !conversation.turns[turn].read.isSubset(of: known) {
                (conversation.turns[turn].answer, conversation.turns[turn].sources, conversation.turns[turn].read) = ("", [], [])
                conversation.turns[turn].outcome = .removed
            }
            guard conversation != conversations[index] else { continue }
            conversations[index] = conversation
            if current.id == conversation.id { current = conversation }
            save(conversation)
        }
    }
}
