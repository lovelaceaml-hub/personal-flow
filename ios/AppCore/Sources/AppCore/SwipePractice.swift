import Foundation

/// Word-level alignment keeps a skipped word from marking every subsequent
/// word wrong. Only the expected words and an extra-word count leave the scorer.
struct SwipePractice {
    static let prompts = [
        "Hello world good morning",
        "Thank you for the message",
        "Please call me when you get home",
        "The blue notebook is on the table",
        "What time are we meeting tomorrow"
    ]

    var matched = 0
    var missing: [String] = []
    var changed: [String] = []
    var extra = 0
    var total: Int { matched + missing.count + changed.count }
    var perfect: Bool { matched == total && extra == 0 }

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

#if os(iOS)
import SwiftUI

struct SwipePracticeView: View {
    @State private var index = 0
    @State private var attempt = ""
    @State private var checked = false
    @FocusState private var editing: Bool

    var body: some View {
        let prompt = SwipePractice.prompts[index]
        Form {
            Section {
                Text(prompt).font(.title3.weight(.semibold)).textSelection(.disabled)
                TextField("Swipe the words above", text: $attempt, axis: .vertical)
                    .lineLimit(2...4)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .onChange(of: attempt) { _, _ in checked = false }
                Button("Check words") {
                    editing = false
                    checked = true
                }
                .disabled(attempt.isEmpty)
            } header: {
                Text("Sentence \(index + 1) of \(SwipePractice.prompts.count)")
            } footer: {
                Text("Use the globe to select Personal Flow. Lift after each word and skip the spacebar. The check ignores capitalization and punctuation.")
            }
            if checked {
                Section("Result") {
                    if let result = SwipePractice.compare(attempt, with: prompt) {
                        Label("\(result.matched) of \(result.total) words matched",
                              systemImage: result.perfect ? "checkmark.circle.fill" : "text.magnifyingglass")
                        if !result.missing.isEmpty { LabeledContent("Missing", value: result.missing.joined(separator: ", ")) }
                        if !result.changed.isEmpty { LabeledContent("Different word for", value: result.changed.joined(separator: ", ")) }
                        if result.extra > 0 { LabeledContent("Extra words", value: String(result.extra)) }
                    } else {
                        Text("Try again with just the sample sentence.")
                    }
                }
            }
            Section {
                Button("Try again") { restart() }
                Button("Next sentence") {
                    index = (index + 1) % SwipePractice.prompts.count
                    restart()
                }
            } footer: {
                Text("This check compares the text on your iPhone. Practice text clears when you leave this screen.")
            }
        }
        .navigationTitle("Swipe check")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { editing = true }
        .onDisappear { attempt = ""; checked = false }
    }

    private func restart() {
        checked = false
        attempt = ""
        editing = true
    }
}
#endif
