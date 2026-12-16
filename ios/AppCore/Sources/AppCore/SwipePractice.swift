import Foundation

/// Word-level alignment keeps a skipped word from marking every subsequent
/// word wrong. Only the expected words and an extra-word count leave the scorer.
struct SwipePractice: Equatable {
    static let prompts = [
        "Hello world good morning",
        "Thank you for the message",
        "Please call me when you get home",
        "The blue notebook is on the table",
        "What time are we meeting tomorrow"
    ]
    static let quickPrompt = "Hello world good morning hello world good morning"

    static func prompt(for size: SwipePracticeSize, completedPromptCount: Int) -> String {
        switch size {
        case .eightWords: quickPrompt
        case .hundredWords: prompts[max(0, completedPromptCount) % prompts.count]
        }
    }

    var matched = 0
    var missing: [String] = []
    var changed: [String] = []
    var extra = 0
    var total: Int { matched + missing.count + changed.count }
    var perfect: Bool { matched == total && extra == 0 }
    var errorCount: Int { missing.count + changed.count + extra }

    static func compare(_ attempt: String, with prompt: String) -> SwipePractice? {
        // Bound pasted input before constructing the alignment table.
        guard attempt.utf8.prefix(2049).count <= 2048 else { return nil }
        func words(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let expected = words(prompt)
        let typed = words(attempt)
        guard !expected.isEmpty, expected.count <= 16, typed.count <= 32 else { return nil }
        var costs = Array(repeating: Array(0...typed.count), count: expected.count + 1)
        for i in expected.indices {
            costs[i + 1][0] = i + 1
            for j in typed.indices {
                let replace = costs[i][j] + (expected[i] == typed[j] ? 0 : 1)
                costs[i + 1][j + 1] = min(replace, costs[i][j + 1] + 1, costs[i + 1][j] + 1)
            }
        }
        var result = SwipePractice()
        var i = expected.count
        var j = typed.count
        while i > 0 || j > 0 {
            if i > 0, j > 0, expected[i - 1] == typed[j - 1] {
                result.matched += 1
                i -= 1
                j -= 1
            } else if i > 0, costs[i][j] == costs[i - 1][j] + 1 {
                i -= 1
                result.missing.append(expected[i])
            } else if j > 0, costs[i][j] == costs[i][j - 1] + 1 {
                j -= 1
                result.extra += 1
            } else {
                i -= 1
                j -= 1
                result.changed.append(expected[i])
            }
        }
        result.missing.reverse()
        result.changed.reverse()
        return result
    }
}

enum SwipePracticeKeyboard: String, Codable, CaseIterable, Identifiable {
    case apple
    case personalFlow
    case preUpgradeBaseline

    var id: String { rawValue }
    var title: String {
        switch self {
        case .apple: "Apple keyboard"
        case .personalFlow: "Personal Flow"
        case .preUpgradeBaseline: "Pre-upgrade baseline"
        }
    }
}

enum SwipePracticeSize: String, Codable, CaseIterable, Identifiable {
    case eightWords
    case hundredWords

    var id: String { rawValue }
    var targetWords: Int { self == .eightWords ? 8 : 100 }
    var title: String { self == .eightWords ? "8-word check" : "~100-word check" }
}

/// A saved run contains only aggregate counts and timings, never attempted or prompt text.
struct SwipePracticeSummary: Codable, Equatable, Identifiable {
    var id = UUID()
    var keyboard: SwipePracticeKeyboard
    var size: SwipePracticeSize
    var promptCount = 0
    var expectedWords = 0
    var matchedWords = 0
    var missingWords = 0
    var changedWords = 0
    var extraWords = 0
    var manualCorrections: Int?
    var elapsedMilliseconds = 0
    var completedAt = Date()

    var errorCount: Int { missingWords + changedWords + extraWords }
    var accuracyPercent: Double {
        guard expectedWords > 0 else { return 0 }
        return Double(matchedWords) * 100 / Double(expectedWords)
    }
    var elapsedSeconds: Double { Double(elapsedMilliseconds) / 1_000 }

    mutating func record(_ result: SwipePractice, elapsedMilliseconds: Int) {
        promptCount += 1
        expectedWords += result.total
        matchedWords += result.matched
        missingWords += result.missing.count
        changedWords += result.changed.count
        extraWords += result.extra
        self.elapsedMilliseconds += max(0, elapsedMilliseconds)
    }

    mutating func recordManualCorrections(_ count: Int) {
        guard let current = manualCorrections else { return }
        manualCorrections = current + max(0, count)
    }
}

struct SwipePracticeTotals: Equatable {
    var sessions = 0
    var promptCount = 0
    var expectedWords = 0
    var matchedWords = 0
    var missingWords = 0
    var changedWords = 0
    var extraWords = 0
    var manualCorrections = 0
    var hasCorrectionCounts = false
    var elapsedMilliseconds = 0

    var errorCount: Int { missingWords + changedWords + extraWords }
    var accuracyPercent: Double {
        guard expectedWords > 0 else { return 0 }
        return Double(matchedWords) * 100 / Double(expectedWords)
    }
    var averageRunSeconds: Double {
        guard sessions > 0 else { return 0 }
        return Double(elapsedMilliseconds) / 1_000 / Double(sessions)
    }

    mutating func include(_ summary: SwipePracticeSummary) {
        sessions += 1
        promptCount += summary.promptCount
        expectedWords += summary.expectedWords
        matchedWords += summary.matchedWords
        missingWords += summary.missingWords
        changedWords += summary.changedWords
        extraWords += summary.extraWords
        elapsedMilliseconds += summary.elapsedMilliseconds
        if let corrections = summary.manualCorrections {
            hasCorrectionCounts = true
            manualCorrections += corrections
        }
    }
}

struct SwipePracticeHistory: Codable, Equatable {
    static let defaultsKey = "swipePracticeAggregateHistory"
    static let maximumSavedRuns = 30
    private(set) var runs: [SwipePracticeSummary] = []

    init(runs: [SwipePracticeSummary] = []) {
        self.runs = Array(runs.prefix(Self.maximumSavedRuns))
    }

    mutating func append(_ summary: SwipePracticeSummary) {
        runs.insert(summary, at: 0)
        if runs.count > Self.maximumSavedRuns {
            runs.removeLast(runs.count - Self.maximumSavedRuns)
        }
    }

    mutating func clear() { runs.removeAll() }

    func totals(for keyboard: SwipePracticeKeyboard, size: SwipePracticeSize) -> SwipePracticeTotals {
        runs.reduce(into: SwipePracticeTotals()) { totals, run in
            if run.keyboard == keyboard && run.size == size { totals.include(run) }
        }
    }

    static func load(from defaults: UserDefaults) -> SwipePracticeHistory {
        guard let data = defaults.data(forKey: defaultsKey),
              let history = try? JSONDecoder().decode(SwipePracticeHistory.self, from: data) else {
            return SwipePracticeHistory()
        }
        return SwipePracticeHistory(runs: history.runs)
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

#if os(iOS)
import SwiftUI

struct SwipePracticeView: View {
    @State private var selectedKeyboard: SwipePracticeKeyboard = .personalFlow
    @State private var dashboardSize: SwipePracticeSize = .eightWords
    @State private var trackCorrections = false
    @State private var history = SwipePracticeHistory.load(from: .standard)
    @State private var run: ActiveRun?
    @State private var attempt = ""
    @State private var correctionCount = 0
    @State private var invalidAttempt = false
    @State private var confirmRestart = false
    @State private var confirmClear = false
    @FocusState private var editing: Bool

    private struct ActiveRun {
        var summary: SwipePracticeSummary
        var promptStartedAtUptime: TimeInterval
        var currentResult: SwipePractice?
    }

    private var currentPrompt: String? {
        guard let run else { return nil }
        // Scoring increments the count. Keep the scored prompt visible until Next.
        let index = run.summary.promptCount - (run.currentResult == nil ? 0 : 1)
        return SwipePractice.prompt(for: run.summary.size, completedPromptCount: max(0, index))
    }

    var body: some View {
        Form {
            if let run {
                activeRunSection(run)
                if let result = run.currentResult {
                    scoredPromptSection(result, summary: run.summary)
                }
            } else {
                setupSection
                if let summary = completedSummary {
                    completedSection(summary)
                }
            }

            dashboardSection
        }
        .navigationTitle("Swipe check")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { editing = run != nil && run?.currentResult == nil }
        .onDisappear {
            // Unfinished input is transient; a run is saved only when completed.
            attempt = ""
            run = nil
        }
        .confirmationDialog("Restart and discard this unfinished run?", isPresented: $confirmRestart) {
            Button("Restart run", role: .destructive) {
                if let size = run?.summary.size { startRun(size) }
            }
        }
        .confirmationDialog("Clear all saved swipe results on this iPhone?", isPresented: $confirmClear) {
            Button("Clear results", role: .destructive) {
                history.clear()
                history.save(to: .standard)
            }
        } message: {
            Text("Only aggregate counts and elapsed times are saved. No practice text is stored.")
        }
    }

    private var completedSummary: SwipePracticeSummary? {
        guard run == nil else { return nil }
        return history.runs.first
    }

    private var setupSection: some View {
        Group {
            Section("Compare keyboards") {
                Picker("Keyboard used", selection: $selectedKeyboard) {
                    ForEach(SwipePracticeKeyboard.allCases) { keyboard in
                        Text(keyboard.title).tag(keyboard)
                    }
                }
                Text("Choose the keyboard label yourself before each run. iOS does not tell this screen which keyboard entered the text. The pre-upgrade baseline is a label for an older build you tested manually.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Track manual corrections", isOn: $trackCorrections)
                Text("For a fair uncorrected score, leave this off and score each sentence before fixing mistakes. When on, score first, then optionally edit the text and count those corrections below.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Choose a run") {
                Button("Start 8-word check") { startRun(.eightWords) }
                Button("Start ~100-word practice") { startRun(.hundredWords) }
                Text("The 8-word check uses one fixed sentence. The longer practice cycles through the same five fixed prompts, one sentence at a time; it stops at the first complete sentence after 100 expected words.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func activeRunSection(_ activeRun: ActiveRun) -> some View {
        Section {
            if let prompt = currentPrompt {
                Text("\(activeRun.summary.expectedWords) / \(activeRun.summary.size.targetWords) expected words scored")
                    .font(.caption).foregroundStyle(.secondary)
                ProgressView(value: min(1, Double(activeRun.summary.expectedWords) / Double(activeRun.summary.size.targetWords)))
                Text(prompt).font(.title3.weight(.semibold)).textSelection(.disabled)
                TextField("Swipe the words above", text: $attempt, axis: .vertical)
                    .lineLimit(2...4)
                    .focused($editing)
                    .onChange(of: attempt) { _, _ in
                        invalidAttempt = false
                    }
                if invalidAttempt {
                    Text("This entry is too long to score. Restart this sentence and try the fixed prompt.")
                        .font(.footnote).foregroundStyle(.red)
                    Button("Clear entry and retry this sentence") { retryCurrentPrompt() }
                }
                if activeRun.currentResult == nil {
                    Button("Score this sentence") { scoreCurrentPrompt() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Text("Your score is saved for this sentence. You can now make and count corrections if you enabled correction tracking.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if activeRun.summary.manualCorrections != nil {
                        Stepper("Corrections after scoring: \(correctionCount)", value: $correctionCount, in: 0...32)
                    }
                    if activeRun.summary.expectedWords >= activeRun.summary.size.targetWords {
                        Button("Save run results") { completeRun() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Score next sentence") { nextPrompt() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            Button("Restart run", role: .destructive) { confirmRestart = true }
        } header: {
            Text("\(activeRun.summary.keyboard.title) · \(activeRun.summary.size.title)")
        } footer: {
            Text("Each sentence is timed from when it appears until you score it. This includes pauses, but iOS does not expose per-lift insertion timing. The keyboard label is your selection. The dashboard saves only totals.")
        }
    }

    private func scoredPromptSection(_ result: SwipePractice, summary: SwipePracticeSummary) -> some View {
        Section("Sentence score") {
            Label("\(result.matched) of \(result.total) expected words matched",
                  systemImage: result.perfect ? "checkmark.circle.fill" : "text.magnifyingglass")
            LabeledContent("Errors", value: String(result.errorCount))
            if !result.missing.isEmpty { LabeledContent("Missing", value: result.missing.joined(separator: ", ")) }
            if !result.changed.isEmpty { LabeledContent("Different word for", value: result.changed.joined(separator: ", ")) }
            if result.extra > 0 { LabeledContent("Extra words", value: String(result.extra)) }
            Divider()
            LabeledContent("Run accuracy", value: "\(summary.accuracyPercent.formatted(.number.precision(.fractionLength(0))))%")
            LabeledContent("Run errors", value: String(summary.errorCount))
        }
    }

    private func completedSection(_ summary: SwipePracticeSummary) -> some View {
        Section("Latest completed run") {
            Label("\(summary.accuracyPercent.formatted(.number.precision(.fractionLength(1))))% word accuracy",
                  systemImage: summary.errorCount == 0 ? "checkmark.circle.fill" : "chart.bar")
            LabeledContent("Keyboard label", value: summary.keyboard.title)
            LabeledContent("Expected words", value: String(summary.expectedWords))
            LabeledContent("Errors", value: String(summary.errorCount))
            LabeledContent("Prompts", value: String(summary.promptCount))
            LabeledContent("Elapsed", value: formattedTime(summary.elapsedSeconds))
            if let corrections = summary.manualCorrections {
                LabeledContent("Manual corrections", value: String(corrections))
            }
        }
    }

    private var dashboardSection: some View {
        Section {
            Picker("Run length", selection: $dashboardSize) {
                ForEach(SwipePracticeSize.allCases) { size in Text(size.title).tag(size) }
            }
            ForEach(SwipePracticeKeyboard.allCases) { keyboard in
                let totals = history.totals(for: keyboard, size: dashboardSize)
                VStack(alignment: .leading, spacing: 4) {
                    Text(keyboard.title).font(.headline)
                    if totals.sessions == 0 {
                        Text("No completed runs").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("\(totals.accuracyPercent.formatted(.number.precision(.fractionLength(1))))% · \(totals.matchedWords)/\(totals.expectedWords) matched")
                        Text("\(totals.errorCount) errors · \(formattedTime(totals.averageRunSeconds)) average · \(totals.sessions) run(s)")
                            .font(.footnote).foregroundStyle(.secondary)
                        if totals.hasCorrectionCounts {
                            Text("\(totals.manualCorrections) manually counted corrections")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 3)
            }

            if !history.runs.isEmpty {
                DisclosureGroup("Recent runs (\(history.runs.count))") {
                    ForEach(history.runs) { summary in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(summary.keyboard.title) · \(summary.size.title)").font(.subheadline.weight(.semibold))
                            Text("\(summary.accuracyPercent.formatted(.number.precision(.fractionLength(1))))% · \(summary.matchedWords)/\(summary.expectedWords) · \(summary.errorCount) errors · \(formattedTime(summary.elapsedSeconds))")
                                .font(.footnote)
                            Text(summary.completedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button("Clear saved results", role: .destructive) { confirmClear = true }
            }
        } header: {
            Text("Saved comparison dashboard")
        } footer: {
            Text("Results stay on this iPhone and contain only totals, the keyboard label you chose, run size, and elapsed time. Compare the same prompts and run length. No result can verify the selected keyboard or attribute raw insertion latency to individual swipes.")
        }
    }

    private func startRun(_ size: SwipePracticeSize) {
        let summary = SwipePracticeSummary(
            keyboard: selectedKeyboard,
            size: size,
            manualCorrections: trackCorrections ? 0 : nil
        )
        run = ActiveRun(summary: summary, promptStartedAtUptime: ProcessInfo.processInfo.systemUptime,
                        currentResult: nil)
        attempt = ""
        correctionCount = 0
        invalidAttempt = false
        editing = true
    }

    private func scoreCurrentPrompt() {
        guard var active = run, let prompt = currentPrompt,
              let result = SwipePractice.compare(attempt, with: prompt) else {
            invalidAttempt = true
            return
        }
        editing = false
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - active.promptStartedAtUptime) * 1_000)
        active.summary.record(result, elapsedMilliseconds: elapsed)
        active.currentResult = result
        run = active
        correctionCount = 0
    }

    private func retryCurrentPrompt() {
        guard var active = run, active.currentResult == nil else { return }
        attempt = ""
        invalidAttempt = false
        active.promptStartedAtUptime = ProcessInfo.processInfo.systemUptime
        run = active
        editing = true
    }

    private func nextPrompt() {
        guard var active = run else { return }
        active.summary.recordManualCorrections(correctionCount)
        active.promptStartedAtUptime = ProcessInfo.processInfo.systemUptime
        active.currentResult = nil
        run = active
        attempt = ""
        correctionCount = 0
        invalidAttempt = false
        editing = true
    }

    private func completeRun() {
        guard var active = run, active.currentResult != nil,
              active.summary.expectedWords >= active.summary.size.targetWords else { return }
        active.summary.recordManualCorrections(correctionCount)
        active.summary.completedAt = Date()
        history.append(active.summary)
        history.save(to: .standard)
        run = nil
        attempt = ""
        correctionCount = 0
        editing = false
    }

    private func formattedTime(_ seconds: Double) -> String {
        "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
    }
}
#endif
