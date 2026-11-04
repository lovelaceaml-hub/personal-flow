#if os(iOS)
import Foundation
import Observation
import PersonalFlowContracts

/// What the console tabs show, and the one place that talks to `ConsoleClient`.
///
/// Every list carries its own loading and error state, because "empty" and "could not
/// reach the Mac" look identical on screen and mean opposite things — an empty Dictionary
/// invites him to add a word, an unreachable Mac invites him to check Tailscale.
@MainActor
@Observable
public final class ConsoleStore {

    public enum LoadState: Equatable, Sendable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    public private(set) var history: [ConsoleClient.HistoryItem] = []
    public private(set) var historyState: LoadState = .idle
    public private(set) var vocabulary: [ConsoleClient.VocabularyItem] = []
    public private(set) var vocabularyState: LoadState = .idle
    public private(set) var snippets: [ConsoleClient.SnippetItem] = []
    public private(set) var snippetsState: LoadState = .idle
    /// Set by any write that failed, so a refused save says why instead of doing nothing.
    public private(set) var lastWriteError: String?

    private var client: ConsoleClient
    private let credentials: DeviceCredentials

    public init(credentials: DeviceCredentials) {
        self.credentials = credentials
        self.client = ConsoleClient(credentials: credentials)
    }

    /// The endpoint can change under us (Settings › Change address), and `ConsoleClient`
    /// reads it through `DeviceCredentials` on every request, so nothing needs rebuilding —
    /// but pairing replaces the token, and a client built before that would keep a stale
    /// `notPaired`. Cheap to rebuild, so it is rebuilt.
    public func refreshClient() {
        client = ConsoleClient(credentials: credentials)
    }

    // MARK: - Loads

    public func loadHistory() async {
        guard credentials.isPaired else { historyState = .idle; return }
        historyState = .loading
        do {
            history = try await client.history()
            historyState = .loaded
        } catch {
            historyState = .failed(message(for: error))
        }
    }

    public func loadVocabulary() async {
        guard credentials.isPaired else { vocabularyState = .idle; return }
        vocabularyState = .loading
        do {
            vocabulary = try await client.vocabulary()
            vocabularyState = .loaded
        } catch {
            vocabularyState = .failed(message(for: error))
        }
    }

    public func loadSnippets() async {
        guard credentials.isPaired else { snippetsState = .idle; return }
        snippetsState = .loading
        do {
            snippets = try await client.snippets()
            snippetsState = .loaded
        } catch {
            snippetsState = .failed(message(for: error))
        }
    }

    // MARK: - Writes

    /// Every write reloads the list it changed rather than editing the local copy. The Mac
    /// normalises what it stores (trimming, upsert on conflict, profile assignment), so a
    /// locally-patched list would drift from the truth in ways only visible much later.
    public func addVocabulary(wrong: String, correct: String) async -> Bool {
        await write({ try await client.addVocabulary(wrong: wrong, correct: correct) },
                    then: loadVocabulary)
    }

    public func deleteVocabulary(id: Int) async -> Bool {
        await write({ try await client.deleteVocabulary(id: id) }, then: loadVocabulary)
    }

    public func addSnippet(trigger: String, expansion: String) async -> Bool {
        await write({ try await client.addSnippet(trigger: trigger, expansion: expansion) },
                    then: loadSnippets)
    }

    public func deleteSnippet(id: Int) async -> Bool {
        await write({ try await client.deleteSnippet(id: id) }, then: loadSnippets)
    }

    public func deleteHistory(id: Int) async -> Bool {
        await write({ try await client.deleteHistory(id: id) }, then: loadHistory)
    }

    public func quickLearn(historyID: Int, wrong: String, correct: String) async -> Bool {
        let ok = await write({ try await client.quickLearn(historyID: historyID, wrong: wrong, correct: correct) },
                             then: loadVocabulary)
        return ok
    }

    public func clearWriteError() { lastWriteError = nil }

    private func write(
        _ action: () async throws -> Void,
        then reload: () async -> Void
    ) async -> Bool {
        lastWriteError = nil
        do {
            try await action()
            await reload()
            return true
        } catch {
            lastWriteError = message(for: error)
            return false
        }
    }

    private func message(for error: any Error) -> String {
        (error as? DictateError)?.message ?? error.localizedDescription
    }
}
#endif
