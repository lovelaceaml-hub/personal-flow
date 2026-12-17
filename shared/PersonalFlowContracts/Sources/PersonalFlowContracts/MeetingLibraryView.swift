import SwiftUI

private let meetingTeal = Color(red: 0.04, green: 0.48, blue: 0.45)

private func meetingTime(_ seconds: TimeInterval) -> String {
    let value = max(0, Int(seconds.isFinite ? seconds : 0))
    return String(format: "%02d:%02d", value / 60, value % 60)
}

/// Local meeting library shared by the desktop and companion app.
public struct MeetingLibraryView: View {
    private let archive: MeetingArchive
    private let config: CloudConfig
    private let revision: Int
    private let onStart: () -> Void
    private let beforeDelete: @MainActor (UUID) async throws -> Void
    @State private var records: [MeetingRecord] = []
    @State private var query = ""
    @State private var hits: [MeetingHit] = []
    @State private var selected: MeetingRecord?
    @State private var sourceID: UUID?
    @State private var error: String?
    @State private var loaded = false
    @State private var asking = false
    @State private var answer: MeetingAnswer?
    @State private var confirmAsk = false
    @State private var askingAI = false

    public init(archive: MeetingArchive, config: CloudConfig = CloudConfig(), revision: Int = 0,
                beforeDelete: @escaping @MainActor (UUID) async throws -> Void = { _ in },
                onStart: @escaping () -> Void) {
        self.archive = archive
        self.config = config
        self.revision = revision
        self.onStart = onStart
        self.beforeDelete = beforeDelete
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center) {
                    heading
                    Spacer(minLength: 8)
                    recordButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    recordButton
                }
            }
            Picker("Find in meetings", selection: $asking) {
                Text("Search").tag(false)
                Text("Ask").tag(true)
            }.pickerStyle(.segmented)
            TextField(asking ? "Ask about your meetings" : "Search transcripts", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search meetings or ask a question")
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                Button("Try again") { Task { await reload() } }
            }
            if !loaded {
                ProgressView()
            } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if records.isEmpty {
                    ContentUnavailableView("No meetings yet", systemImage: "waveform",
                        description: Text("Record a meeting to keep its transcript and decisions here."))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(records) { record in
                                Button {
                                    sourceID = nil
                                    selected = record
                                } label: {
                                    HStack {
                                        Image(systemName: "waveform").foregroundStyle(meetingTeal)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(record.title).font(.headline)
                                            Text(record.startedAt, style: .date).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }.padding(12).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                }
            } else if asking {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if config.hasAnthropicKey || config.hasASRKey {
                            Button("Ask AI across all meetings") { confirmAsk = true }
                                .disabled(askingAI)
                        }
                        if askingAI { ProgressView("Checking sources") }
                        if let answer {
                            Text(answer.usedProvider ? "AI answer" : "Local matching passages")
                                .font(.caption.bold()).foregroundStyle(.secondary)
                            Text(answer.text).textSelection(.enabled)
                            if answer.hasEvidence {
                                Text("Sources").font(.headline)
                                ForEach(answer.evidence, id: \.segment.id) { evidence in
                                    Button {
                                        sourceID = evidence.segment.id
                                        selected = records.first { $0.id == evidence.meetingID }
                                    } label: {
                                        Text("\(evidence.title) · \(meetingTime(evidence.segment.start))")
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Matching transcript passages").font(.headline)
                        if hits.isEmpty { Text("No matching passages. Try a different word.").foregroundStyle(.secondary) }
                        ForEach(hits, id: \.segment.id) { hit in
                            Button {
                                sourceID = hit.segment.id
                                selected = records.first { $0.id == hit.meetingID }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(hit.title) · \(meetingTime(hit.segment.start))").font(.caption.bold()).foregroundStyle(meetingTeal)
                                    Text(hit.segment.text).foregroundStyle(.primary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding()
        .task(id: revision) { await reload() }
        .task(id: query) {
            let current = query
            guard !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { hits = []; return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let results = try await archive.search(current)
                guard !Task.isCancelled else { return }
                hits = results
                answer = MeetingIntelligence.answer(current, in: records)
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
        .sheet(item: $selected, onDismiss: { Task { await reload() } }) { record in
            MeetingDetailView(record: record, archive: archive, config: config, sourceID: sourceID, beforeDelete: beforeDelete)
        }
        .confirmationDialog("Send meeting transcripts to AI?", isPresented: $confirmAsk, titleVisibility: .visible) {
            Button("Send and ask") {
                let question = query
                let scope = records
                askingAI = true
                Task {
                    defer { askingAI = false }
                    do {
                        let result = try await MeetingIntelligence.answerWithProvider(question, in: scope, config: config)
                        if query == question && records == scope { answer = result }
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your question and transcripts from all listed meetings will be sent to the configured AI provider. Provider charges may apply.")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Meetings").font(.largeTitle.bold())
            Text("Record and revisit conversations.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var recordButton: some View {
        Button(action: onStart) { Label("Record meeting", systemImage: "mic.fill") }
            .buttonStyle(.borderedProminent).tint(meetingTeal)
    }

    @MainActor private func reload() async {
        do {
            records = try await archive.records()
            if !query.isEmpty {
                hits = try await archive.search(query)
                answer = MeetingIntelligence.answer(query, in: records)
            }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }
}

public struct MeetingDetailView: View {
    private let record: MeetingRecord
    private let archive: MeetingArchive
    private let config: CloudConfig
    private let sourceID: UUID?
    private let beforeDelete: @MainActor (UUID) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var cloudSummary: MeetingSummary?
    @State private var confirmSummary = false
    @State private var summarizing = false

    public init(record: MeetingRecord, archive: MeetingArchive, config: CloudConfig = CloudConfig(), sourceID: UUID? = nil,
                beforeDelete: @escaping @MainActor (UUID) async throws -> Void = { _ in }) {
        self.record = record
        self.archive = archive
        self.config = config
        self.sourceID = sourceID
        self.beforeDelete = beforeDelete
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(record.title).font(.title.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            Text(record.startedAt, style: .date).font(.subheadline).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        section("Summary") {
                            let summary = cloudSummary ?? MeetingIntelligence.summarize(record)
                            if let first = summary.evidence.first?.segment {
                                Text(summary.overview)
                                sourceButton(first) { withAnimation { proxy.scrollTo(first.id, anchor: .top) } }
                            } else { Text("No transcript available yet.").foregroundStyle(.secondary) }
                            if config.hasAnthropicKey || config.hasASRKey {
                                Button("Summarize with AI") { confirmSummary = true }
                                    .disabled(record.segments.isEmpty || summarizing)
                            }
                            if summarizing { ProgressView("Preparing summary") }
                            if cloudSummary != nil {
                                Text(cloudSummary?.usedProvider == true ? "AI summary. Check the sources." : "Local summary. AI review was unavailable.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        insightSection("Decisions", kind: .decision, proxy: proxy)
                        insightSection("Action items", kind: .action, proxy: proxy)
                        section("Transcript") {
                            ForEach(record.segments) { segment in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text([meetingTime(segment.start), segment.speaker].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption.bold()).foregroundStyle(meetingTeal)
                                    Text(segment.text).textSelection(.enabled)
                                }.id(segment.id)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .task {
                    if let sourceID { proxy.scrollTo(sourceID, anchor: .top) }
                }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            Divider()
            Button("Delete meeting", role: .destructive) { confirmDelete = true }
        }
        .padding()
        .frame(minWidth: 280, idealWidth: 520, minHeight: 360, idealHeight: 600)
        .confirmationDialog("Delete this meeting?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete meeting", role: .destructive) {
                Task {
                    do {
                        try await beforeDelete(record.id)
                        try await archive.delete(record.id)
                        dismiss()
                    }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The meeting and its transcript will be permanently removed.")
        }
        .confirmationDialog("Send this meeting for AI summary?", isPresented: $confirmSummary, titleVisibility: .visible) {
            Button("Send and summarize") {
                summarizing = true
                Task {
                    defer { summarizing = false }
                    do { cloudSummary = try await MeetingIntelligence.summarizeWithProvider(record, config: config) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The transcript for this meeting will be sent to your configured AI provider. Provider charges may apply.")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func sourceButton(_ segment: MeetingSegment, action: @escaping () -> Void) -> some View {
        Button("Source · \(meetingTime(segment.start))", action: action)
            .font(.caption).tint(meetingTeal)
    }

    private func insightSection(_ title: String, kind: MeetingInsight.Kind, proxy: ScrollViewProxy) -> some View {
        section(title) {
            let items = (cloudSummary ?? MeetingIntelligence.summarize(record)).insights.filter { $0.kind == kind }
            if items.isEmpty { Text("None identified.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(items) { item in
                Text(item.text)
                ForEach(item.segmentIDs, id: \.self) { id in
                    if let segment = record.segments.first(where: { $0.id == id }) {
                        sourceButton(segment) { withAnimation { proxy.scrollTo(id, anchor: .top) } }
                    }
                }
            }
        }
    }
}
