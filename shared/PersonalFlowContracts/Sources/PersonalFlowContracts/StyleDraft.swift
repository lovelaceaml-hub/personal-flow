import Foundation

/// A style while it is being edited, with the version the edit began from. The keyboard, the app and another
/// device can all change the same style, so a save goes part by part and asks when both changed the same one.
public struct StyleDraft: Equatable, Sendable {
    public let original: ToneProfile
    public var edited: ToneProfile
    /// Not in the library yet.
    public let isNew: Bool

    public init(_ style: ToneProfile, isNew: Bool = false) {
        original = style
        edited = style
        self.isNew = isNew
    }

    public static func new() -> StyleDraft { StyleDraft(ToneProfile(name: "", instructions: "", freedom: ToneProfile.mayRewrite(ToneProfile.ownID) ? .reword : .light), isNew: true) }

    public var isChanged: Bool { edited != original }

    /// This edit on top of what is saved now, or `nil` when the person has to choose: both changed the same
    /// part, or the style was deleted meanwhile.
    public func merged(onto saved: ToneProfile?) -> ToneProfile? {
        guard let saved else { return isNew ? edited : nil }
        let result = combined(with: saved)
        return result.isClash ? nil : result.style
    }

    /// The same, with this edit winning wherever both changed something.
    public func overriding(_ saved: ToneProfile?) -> ToneProfile {
        saved.map { combined(with: $0).style } ?? edited
    }

    /// The place in the list is not part of an edit, so it stays as it is stored.
    private func combined(with saved: ToneProfile) -> (style: ToneProfile, isClash: Bool) {
        var style = saved
        var isClash = false
        func take<Value: Equatable>(_ key: WritableKeyPath<ToneProfile, Value>) {
            let mine = edited[keyPath: key], before = original[keyPath: key], now = saved[keyPath: key]
            guard mine != before else { return }
            if now != before, now != mine { isClash = true }
            style[keyPath: key] = mine
        }
        take(\.name)
        take(\.instructions)
        take(\.summary)
        take(\.freedom)
        take(\.exampleBefore)
        take(\.exampleAfter)
        take(\.isHidden)
        take(\.isForSelections)
        return (style, isClash)
    }
}
