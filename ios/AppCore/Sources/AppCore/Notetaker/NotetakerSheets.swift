#if os(iOS)
import PersonalFlowContracts
import SwiftUI

extension View {
    /// The recording, search and Ask AI over any place. Once, at the root of the app.
    func notetakerSheets(_ notetaker: NotetakerModel) -> some View { modifier(NotetakerSheets(notetaker: notetaker)) }
}

private struct NotetakerSheets: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var notetaker: NotetakerModel

    func body(content: Content) -> some View {
        content
            .sheet(item: $notetaker.sheet) { sheet in
                Group {
                    switch sheet {
                    case .recording: RecordingSheet(notetaker: notetaker)
                    case .search: SearchSheet(notetaker: notetaker)
                    case .ask:
                        AskView(model: notetaker.records.assistant, config: notetaker.host.config, close: { notetaker.sheet = nil }) { notetaker.open($0) }
                            .padding(.top, 10)
                            .background(Color(.systemBackground))
                            .presentationDragIndicator(.visible)
                    }
                }
                .flowTint()
                .problemAlert($notetaker.problem)
            }
            // An alert under a sheet would never be seen.
            .problemAlert(Binding(get: { notetaker.sheet == nil ? notetaker.problem : nil }, set: { notetaker.problem = $0 }))
            .asksToKeep(notetaker, isHere: notetaker.sheet == nil)
            #if DEBUG
            .task { await SampleNotetaker.show(in: notetaker) }
            #endif
            // A sheet would hide that the microphone is on, and how to stop it. A meeting is no activity of the host.
            .onChange(of: notetaker.host.activity) { _, activity in
                switch activity {
                case .recording: notetaker.makeRoom()
                case .idle: notetaker.comeBack()
                case .processing: break
                }
            }
            .onChange(of: notetaker.capture.state) { _, state in if state == .interrupted { notetaker.meetingStopped() } }
            .onChange(of: scenePhase) { _, phase in if phase == .active { notetaker.becameActive() } else { notetaker.write() } }
            // The bar changes without a tap, so VoiceOver is told.
            .onChange(of: notetaker.ending) { _, ending in announce(ending?.words) }
            .onChange(of: notetaker.capture.explanation) { _, words in announce(words) }
    }

    private func announce(_ words: String?) {
        if let words { AccessibilityNotification.Announcement(words).post() }
    }
}

/// One search over meetings, dictations and notes, on this iPhone.
struct SearchSheet: View {
    @Bindable var notetaker: NotetakerModel
    @State private var found = RecordMatches()
    @State private var searched = ""
    @FocusState private var typing: Bool
    private var text: String { notetaker.searchText }

    private struct Look: Equatable {
        let text: String
        /// Moves on when a dictation changed, for example after Retry.
        let revision: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Search meetings, dictations and notes", text: $notetaker.searchText)
                        .focused($typing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .frame(minHeight: 44)
                    if !text.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { notetaker.searchText = "" }
                            .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 44, height: 44).padding(.trailing, -12)
                    }
                }
                .padding(.horizontal, 12)
                .background(Color(.tertiarySystemFill), in: Capsule())
                Button { notetaker.sheet = nil } label: {
                    Image(systemName: "xmark").font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.top, 20)
            .padding(.bottom, 8)
            results
        }
        .background(Color(.systemBackground))
        .presentationDragIndicator(.visible)
        .onAppear { typing = true }
        .task(id: Look(text: text, revision: notetaker.records.historyRevision)) {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            let matches = await notetaker.records.find(text)
            guard !Task.isCancelled else { return }
            (found, searched) = (matches, text)
        }
    }

    @ViewBuilder private var results: some View {
        let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isBlank || found.rows.isEmpty {
            ScrollView {
                Text(isBlank ? "Search works without a network. Nothing you type here leaves this iPhone."
                     : searched == text ? "Nothing found for “\(text)”." : " ")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        } else {
            List(found.rows) { record in
                RecordRow(record, showsCopy: false, isRetrying: isRetrying(record), open: { open(record) }, copy: { _ in },
                          retry: { item in Task { await notetaker.retry(item) } })
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func isRetrying(_ record: FlowRecord) -> Bool {
        if case .dictation(let item) = record { notetaker.records.retryingIDs.contains(item.id) } else { false }
    }

    private func open(_ record: FlowRecord) {
        let passage: UUID? = if case .meeting(let meeting) = record { found.passage(of: meeting.id) } else { nil }
        notetaker.open(record, at: passage)
    }
}
#endif
