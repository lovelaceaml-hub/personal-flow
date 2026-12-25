import PersonalFlowContracts

/// What the wand offers. One menu does two things, and they never look alike: a check mark stands only beside the
/// style of a dictation, which is a setting. A line without one changes the text that is there, now.
struct WandChoices: Equatable {
    enum Dictation: Equatable {
        /// The keyboard is at rest. The choice stays for every dictation.
        case everyTime
        /// While listening. The choice is for this one, and `canKeep` offers to keep it.
        case thisOne(canKeep: Bool)
    }

    /// There is text to change.
    var changesText = false
    /// Empty when nothing may be sent.
    var rewrites: [ToneProfile] = []
    var dictationStyles: [ToneProfile] = []
    var dictationID = ToneProfile.automaticID
    var dictation = Dictation.everyTime

    /// The styles that stand in the menu itself when there are many, in the person's own order.
    /// One that this phone does not offer yet appears by itself once it does. "writing-professional" is Professional
    /// for written text until "work" is released.
    private static let main: Set<String> = ["work", "writing-professional", "personal", "email", ToneProfile.promptID, "technical"]

    var rewriteRows: (shown: [ToneProfile], more: [ToneProfile]) {
        guard rewrites.count > 6, rewrites.contains(where: { Self.main.contains($0.id) }) else { return (rewrites, []) }
        return (rewrites.filter { Self.main.contains($0.id) }, rewrites.filter { !Self.main.contains($0.id) })
    }

    var isEmpty: Bool { !changesText && dictationStyles.isEmpty }

    var dictationName: String { dictationStyles.first { $0.id == dictationID }?.name ?? "Automatic" }
}

#if canImport(UIKit)
import SwiftUI

/// The wand and its pop-up menu, the same at rest, while listening and over a preview.
struct WandMenu: View, Equatable {
    struct Actions {
        var cleanUp: () -> Void = {}
        var rewrite: (ToneProfile) -> Void = { _ in }
        var pickStyle: (String) -> Void = { _ in }
        var keepStyle: () -> Void = {}
    }

    let choices: WandChoices
    /// In a round button, as over a panel. In the bar it stands beside the waveform.
    var isRound = false
    let actions: Actions
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (old: Self, new: Self) -> Bool { old.choices == new.choices && old.isRound == new.isRound }

    var body: some View {
        Menu {
            if choices.changesText {
                Button("Clean up", systemImage: "wand.and.stars", action: actions.cleanUp)
                if !choices.rewrites.isEmpty {
                    Section("By your writing service") { rewrites }
                }
                if !choices.dictationStyles.isEmpty {
                    Section {
                        Menu {
                            dictationStyles
                        } label: {
                            Text("Dictation style")
                            Text(choices.dictationName)
                        }
                    }
                }
            } else {
                Section(choices.dictation == .everyTime ? "Dictation style" : "This dictation") { dictationStyles }
            }
        } label: {
            if isRound {
                KeyboardRoundIcon(icon: "wand.and.stars")
            } else {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(KeyboardPalette.accent(scheme))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        // Clean up stays first, also when the menu opens upward.
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Wand")
        .accessibilityValue(choices.dictationStyles.isEmpty ? "" : "Dictation style \(choices.dictationName)")
        .accessibilityHint(choices.changesText ? "Clean up or rewrite this text, or change the dictation style" : "Changes how a dictation is written")
    }

    @ViewBuilder
    private var rewrites: some View {
        let (shown, more) = choices.rewriteRows
        rows(shown)
        if !more.isEmpty { Menu("More styles") { rows(more) } }
    }

    private func rows(_ styles: [ToneProfile]) -> some View {
        ForEach(styles) { style in
            Button { actions.rewrite(style) } label: {
                Text(style.name)
                if style.mayAddWords { Text("May add words") }
            }
        }
    }

    private var dictationStyles: some View {
        StyleMenuItems(styles: choices.dictationStyles, selected: choices.dictationID, pick: actions.pickStyle,
                       makeDefault: choices.dictation == .thisOne(canKeep: true) ? actions.keepStyle : nil)
    }
}
#endif
