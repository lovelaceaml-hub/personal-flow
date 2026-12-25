import Observation
import SwiftUI

/// The numbers for the chosen days and the same number of days before them.
@MainActor
@Observable
public final class InsightsModel {
    public var days = 7
    public private(set) var current: FlowInsights?
    public private(set) var earlier: FlowInsights?
    public private(set) var failed = false
    private let database: FlowDatabase

    public init(database: FlowDatabase) { self.database = database }

    /// Keeps the last numbers on screen until the new ones are ready.
    public func load() async {
        let days = days
        let database = database
        let result = await Task.detached(priority: .userInitiated) {
            Result { (try database.insights(days: days), try database.earlierInsights(days: days)) }
        }.value
        guard !Task.isCancelled, days == self.days else { return }
        switch result {
        case .success((let now, let before)):
            current = now
            earlier = before
            failed = false
        case .failure:
            failed = true
        }
    }

    /// "1,240 words this week · up 12%", when there is something to count.
    public var digest: String? {
        guard days == 7, let current, current.words > 0 else { return nil }
        let words = "\(current.words.formatted()) word\(current.words == 1 ? "" : "s") this week"
        guard let earlier, let change = FlowWords.change(from: earlier.words, to: current.words) else { return words }
        return change == "same" ? words : "\(words) · \(change)"
    }
}

/// Everything about how dictation is going, in one column.
public struct FlowInsightsView: View {
    @Bindable private var model: InsightsModel
    private let waiting: Int
    private let showAttention: () -> Void

    /// `waiting` counts what `showAttention` lists: recordings this device can do something about.
    public init(model: InsightsModel, waiting: Int, showAttention: @escaping () -> Void) {
        self.model = model
        self.waiting = waiting
        self.showAttention = showAttention
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                InsightsOverview(model: model)
                InsightsDetails(model: model, waiting: waiting, showAttention: showAttention)
            }
            .padding(16)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// What changed: words, time saved and each day.
public struct InsightsOverview: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable private var model: InsightsModel

    public init(model: InsightsModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Days", selection: $model.days) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.failed {
                HStack {
                    Text("The numbers could not be read.").foregroundStyle(FlowTheme.failure)
                    Spacer()
                    Button("Try again") { Task { await model.load() } }
                }
                .flowCard()
            } else if let stats = model.current {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout { InsightsNumbers(model: model) }
                chart(stats)
            } else {
                ProgressView("Loading insights").frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: model.days) { await model.load() }
    }

    private func chart(_ stats: FlowInsights) -> some View {
        let peak = max(1, stats.days.map(\.dictations).max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Dictations each day").font(.footnote).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: stats.days.count > 7 ? 2 : 4) {
                ForEach(stats.days) { day in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.tint.opacity(day.dictations == 0 ? 0.2 : 1))
                        .frame(height: max(2, 72 * CGFloat(day.dictations) / CGFloat(peak)))
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .bottom)
                        .accessibilityLabel(day.date.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue("\(day.dictations) dictations")
                }
            }
            let first = Text(stats.days.first?.date ?? Date(), format: .dateTime.month(.abbreviated).day())
            let last = Text(stats.days.last?.date ?? Date(), format: .dateTime.month(.abbreviated).day())
            let most = Text("Most in a day: \(stats.days.map(\.dictations).max() ?? 0)")
            Group {
                if typeSize.isAccessibilitySize {
                    Text("\(first) to \(last)")
                    most
                } else {
                    HStack {
                        first
                        Spacer()
                        most
                        Spacer()
                        last
                    }
                }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .flowCard()
    }
}

/// Words and time saved for the chosen days, each against the days before. Put them in a row or a column.
public struct InsightsNumbers: View {
    @AppStorage("insights_typing_wpm") private var typingWPM = 55
    private let model: InsightsModel

    public init(model: InsightsModel) { self.model = model }

    public var body: some View {
        if let stats = model.current {
            metric("Words", stats.words.formatted(), model.earlier.flatMap { FlowWords.change(from: $0.words, to: stats.words) })
            metric("Time saved", stats.estimatedMinutesSaved(typingWPM: typingWPM).map(minutes) ?? "None yet", timeChange(stats))
        }
    }

    private func minutes(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))) min" }

    private func timeChange(_ stats: FlowInsights) -> String? {
        guard let before = model.earlier?.estimatedMinutesSaved(typingWPM: typingWPM),
              let now = stats.estimatedMinutesSaved(typingWPM: typingWPM) else { return nil }
        let change = now - before
        return abs(change) < 0.05 ? "same" : "\(change > 0 ? "up" : "down") \(minutes(abs(change)))"
    }

    private func metric(_ label: String, _ value: String, _ change: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).minimumScaleFactor(0.7).lineLimit(1)
            if let change { Text(change).font(.footnote).foregroundStyle(.secondary) }
        }
        .flowCard()
        .accessibilityElement(children: .combine)
    }
}

/// How well it works and where it is used.
public struct InsightsDetails: View {
    @AppStorage("insights_typing_wpm") private var typingWPM = 55
    @Bindable private var model: InsightsModel
    private let waiting: Int
    private let showAttention: () -> Void

    public init(model: InsightsModel, waiting: Int, showAttention: @escaping () -> Void) {
        self.model = model
        self.waiting = waiting
        self.showAttention = showAttention
    }

    public var body: some View {
        if let stats = model.current {
            VStack(alignment: .leading, spacing: 16) {
                section("Health") {
                    if waiting > 0 {
                        Button(action: showAttention) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(FlowTheme.attention)
                                Text("\(waiting) recording\(waiting == 1 ? " needs" : "s need") attention")
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                    let finished = stats.dictations + stats.notes + stats.edits
                    row("Finished", "\(finished.formatted()) of \((finished + stats.failures + stats.uncertain).formatted())")
                    if let seconds = stats.averageProcessingSeconds {
                        row("Average wait", "\(seconds.formatted(.number.precision(.fractionLength(1)))) s")
                    }
                    if stats.skippedPolish > 0 { row("Used without cleanup", stats.skippedPolish.formatted()) }
                    if stats.guarded > 0 { row("Kept your exact words for safety", stats.guarded.formatted()) }
                }
                section("Speaking") {
                    row("Dictations", stats.dictations.formatted())
                    if stats.notes > 0 { row("Voice notes", stats.notes.formatted()) }
                    if stats.edits > 0 { row("Rewrites", stats.edits.formatted()) }
                    if let speed = stats.speechWPM { row("Words per minute", speed.formatted()) }
                    #if os(macOS)
                    row("Days in a row", stats.streak.formatted())
                    #endif
                    Stepper("Typing: \(typingWPM) words a minute", value: $typingWPM, in: 20...120, step: 5)
                    Text("Time saved compares speaking with typing the same words.").font(.footnote).foregroundStyle(.secondary)
                }
                if !stats.sources.isEmpty { section("Sources") { groups(stats.sources) } }
                if !stats.apps.isEmpty { section("Apps") { groups(stats.apps) } }
            }
        }
    }

    private func groups(_ groups: [FlowInsightGroup]) -> some View {
        ForEach(groups) { row($0.name, $0.count.formatted()) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }.flowCard()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
