import SwiftUI

private func meetingTime(_ seconds: TimeInterval) -> String {
    let value = max(0, Int(seconds.isFinite ? seconds : 0))
    return String(format: "%02d:%02d", value / 60, value % 60)
}

/// An open meeting: summary, decisions, action items and transcript.
struct MeetingRecordView: View {
    @Bindable var model: RecordsModel
    let id: UUID
    let config: CloudConfig
    @State private var confirmDelete = false
    @State private var confirmSummary = false
    @State private var summarizing = false
    @State private var error: String?
    @State private var local: MeetingSummary?

    private var record: MeetingRecord? { model.meetingRecords.first { $0.id == id } }

    var body: some View {
        if let record {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Text(record.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text("Meeting · \(FlowWords.moment(record.startedAt))")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let error { Text(error).font(.callout).foregroundStyle(FlowTheme.failure) }
                        summary(record, proxy)
                        insights("Decisions", .decision, record, proxy)
                        insights("Action items", .action, record, proxy)
                        heading("Transcript")
                        ForEach(record.segments) { segment in
                            VStack(alignment: .leading, spacing: 2) {
                                Text([meetingTime(segment.start), segment.speaker].compactMap(\.self).joined(separator: " · "))
                                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                                Text(segment.text).textSelection(.enabled)
                            }
                            .id(segment.id)
                        }
                        Button("Delete meeting", role: .destructive) { confirmDelete = true }
                            .buttonStyle(.bordered).controlSize(.large).foregroundStyle(FlowTheme.failure)
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .task(id: model.startPassage(of: id)) {
                    if let passage = model.startPassage(of: id) { proxy.scrollTo(passage, anchor: .top) }
                }
            }
            .task(id: record) { local = await Task.detached { MeetingIntelligence.summarize(record) }.value }
            .confirmationDialog("Delete this meeting?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete meeting", role: .destructive) {
                    Task {
                        do { try await model.deleteMeeting(id) } catch { self.error = error.localizedDescription }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The meeting and its transcript will be permanently removed.")
            }
            .confirmationDialog("Send this meeting for an AI summary?", isPresented: $confirmSummary, titleVisibility: .visible) {
                Button("Send and summarize") {
                    summarizing = true
                    Task {
                        defer { summarizing = false }
                        do {
                            model.summaries[id] = try await MeetingIntelligence.summarizeWithProvider(record, config: config)
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The transcript will be sent to your AI provider. Provider charges may apply.")
            }
        }
    }

    private var shown: MeetingSummary? { model.summaries[id] ?? local }

    @ViewBuilder private func summary(_ record: MeetingRecord, _ proxy: ScrollViewProxy) -> some View {
        heading("Summary")
        if record.segments.isEmpty {
            Text("There is no transcript yet.").foregroundStyle(.secondary)
        } else if let shown {
            Text(shown.overview).textSelection(.enabled)
            if let first = shown.evidence.first?.segment { source(first, proxy) }
            if let ai = model.summaries[id] {
                Text(ai.usedProvider ? "AI summary. Check it against the transcript." : "The AI summary was unavailable, so this one was made on this device.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if summarizing {
            ProgressView("Preparing summary")
        } else if (config.hasAnthropicKey || config.hasASRKey) && !record.segments.isEmpty && model.summaries[id]?.usedProvider != true {
            Button("Summarize with AI") { confirmSummary = true }.buttonStyle(.bordered)
        }
    }

    /// Left out when there is nothing in it.
    @ViewBuilder private func insights(_ title: String, _ kind: MeetingInsight.Kind, _ record: MeetingRecord, _ proxy: ScrollViewProxy) -> some View {
        let items = shown?.insights.filter { $0.kind == kind } ?? []
        if !items.isEmpty {
            heading(title)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text)
                    ForEach(record.segments.filter { item.segmentIDs.contains($0.id) }) { source($0, proxy) }
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.headline).padding(.top, 8).accessibilityAddTraits(.isHeader)
    }

    private func source(_ segment: MeetingSegment, _ proxy: ScrollViewProxy) -> some View {
        Button("From \(meetingTime(segment.start))") { withAnimation { proxy.scrollTo(segment.id, anchor: .top) } }
            .font(.footnote)
            .buttonStyle(.borderless)
            .frame(minHeight: 32)
    }
}

/// One question about every meeting, answered on this device first.
struct MeetingQuestionView: View {
    @Bindable var model: RecordsModel
    let config: CloudConfig
    @State private var confirming = false
    @State private var error: String?

    private var question: String { model.question.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Ask about meetings").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                TextField("What did we decide about the workshop?", text: $model.question.text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(answer)
                WrapLayout {
                    Button("Find answer", action: answer)
                        .flowProminent()
                        .controlSize(.large)
                        .disabled(question.isEmpty)
                    if config.hasAnthropicKey || config.hasASRKey {
                        Button("Ask AI") { confirming = true }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(question.isEmpty || model.question.isAsking)
                    }
                }
                if model.question.isAsking { ProgressView("Checking your meetings") }
                if let error { Text(error).font(.callout).foregroundStyle(FlowTheme.failure) }
                if let answer = model.question.answer {
                    Text(answer.text).textSelection(.enabled)
                    if answer.usedProvider {
                        Text("AI answer. Check it against the passages.").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(answer.evidence, id: \.segment.id) { evidence in
                        Button("\(evidence.title) · \(meetingTime(evidence.segment.start))") {
                            model.open(meeting: evidence.meetingID, at: evidence.segment.id)
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Send your meetings to AI?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Send and ask") { askProvider() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your question and the transcripts of all your meetings will be sent to your AI provider. Provider charges may apply.")
        }
    }

    private func answer() {
        guard !question.isEmpty else { return }
        model.question.answer = MeetingIntelligence.answer(question, in: model.meetingRecords)
        error = nil
    }

    private func askProvider() {
        let asked = question
        let records = model.meetingRecords
        model.question.isAsking = true
        Task {
            defer { model.question.isAsking = false }
            do {
                let result = try await MeetingIntelligence.answerWithProvider(asked, in: records, config: config)
                if question == asked { model.question.answer = result }
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
