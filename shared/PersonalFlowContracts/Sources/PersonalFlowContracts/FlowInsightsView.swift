import SwiftUI

public struct FlowInsightsView: View {
    private let database: FlowDatabase
    public init(database: FlowDatabase) { self.database = database }
    @AppStorage("insights_typing_wpm") private var typingWPM = 55
    @State private var days = 7
    @State private var result: FlowInsights?
    @State private var failed = false
    @State private var refresh = 0
    private let teal = Color(red: 0.12, green: 0.65, blue: 0.61)

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.path")
                        .font(.title2).foregroundStyle(teal)
                    Text("Insights").font(.title.bold())
                    Spacer()
                    Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh insights")
                }
                Picker("Date range", selection: $days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .pickerStyle(.segmented)
                if failed {
                    ContentUnavailableView("Insights unavailable", systemImage: "exclamationmark.triangle",
                                           description: Text("Refresh to try again."))
                } else if let stats = result {
                    if stats.dictations == 0 {
                        Text("No delivered dictations in this period.")
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                        metric("Words", stats.words.formatted())
                        metric("Dictations", stats.dictations.formatted())
                        metric("Speech speed", stats.speechWPM.map { "\($0) WPM" } ?? "Unavailable")
                        metric("Current streak", "\(stats.streak) days")
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Daily dictations").font(.headline)
                        HStack(alignment: .bottom, spacing: days > 30 ? 0 : 3) {
                            let peak = max(1, stats.days.map(\.dictations).max() ?? 1)
                            ForEach(stats.days) { day in
                                GeometryReader { geo in
                                    VStack {
                                        Spacer(minLength: 0)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(teal.opacity(day.dictations == 0 ? 0.15 : 0.9))
                                            .frame(height: max(2, geo.size.height * CGFloat(day.dictations) / CGFloat(peak)))
                                    }
                                }
                                .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted))
                                .accessibilityValue("\(day.dictations) dictations")
                            }
                        }
                        .frame(height: 96)
                        Text("Peak day: \(stats.days.map(\.dictations).max() ?? 0) dictations")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text(stats.days.first?.date.formatted(date: .abbreviated, time: .omitted) ?? "")
                            Spacer()
                            Text(stats.days.last?.date.formatted(date: .abbreviated, time: .omitted) ?? "")
                        }.font(.caption).foregroundStyle(.secondary)
                        DisclosureGroup("Daily counts") {
                            ForEach(stats.days) { day in
                                row(day.date.formatted(date: .abbreviated, time: .omitted), day.dictations.formatted())
                            }
                        }
                    }
                    .padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Estimated time saved").font(.headline)
                        Text(stats.estimatedMinutesSaved(typingWPM: typingWPM).map {
                            "\($0.formatted(.number.precision(.fractionLength(1)))) min"
                        } ?? "Unavailable").font(.title2.bold()).foregroundStyle(teal)
                        Stepper("Typing baseline: \(typingWPM) WPM", value: $typingWPM, in: 20...120, step: 5)
                        Text("Compares typing with speaking time for timed dictations.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    groups("Sources", stats.sources)
                    groups("Apps", stats.apps)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Processing").font(.headline)
                        row("Average processing", stats.averageProcessingSeconds.map {
                            "\($0.formatted(.number.precision(.fractionLength(1)))) s"
                        } ?? "Unavailable")
                        row("Polish skipped", stats.skippedPolish.formatted())
                        row("Safety guard triggered", stats.guarded.formatted())
                        row("Retryable failures", stats.failures.formatted())
                        row("Uncertain insertions", stats.uncertain.formatted())
                        row("Saved notes", stats.notes.formatted())
                        row("Completed edits", stats.edits.formatted())
                    }
                    Text("Notes and edits are counted separately. Streak uses retained dictation history. Processing time combines recorded transcription and polish time.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading insights")
                }
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task(id: "\(days)-\(refresh)") {
            result = nil
            failed = false
            let selected = days
            let database = database
            do {
                let stats = try await Task.detached(priority: .userInitiated) {
                    try database.insights(days: selected)
                }.value
                guard !Task.isCancelled else { return }
                result = stats
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                result = nil
                failed = true
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func groups(_ title: String, _ groups: [FlowInsightGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if groups.isEmpty { Text("No data").foregroundStyle(.secondary) }
            ForEach(groups) { group in row(group.name, group.count.formatted()) }
        }
    }
}
