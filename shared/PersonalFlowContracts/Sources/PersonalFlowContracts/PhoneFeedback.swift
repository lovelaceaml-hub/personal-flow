import AudioToolbox
import Foundation

/// What the iPhone lets the person feel and hear. The app and its keyboard read the same saved values.
extension FlowDatabase {
    static let keyboardFeedbackSetting = "ios_keyboard_haptics"
    static let interactionSoundsSetting = "ios_interaction_sounds"

    public var hasKeyboardFeedback: Bool { getSettingBool(Self.keyboardFeedbackSetting, default: false) }
    public func setKeyboardFeedback(_ isOn: Bool) throws { try setSettings([Self.keyboardFeedbackSetting: isOn ? "true" : "false"]) }

    public var hasInteractionSounds: Bool { getSettingBool(Self.interactionSoundsSetting, default: false) }
    public func setInteractionSounds(_ isOn: Bool) throws { try setSettings([Self.interactionSoundsSetting: isOn ? "true" : "false"]) }

    /// The keyboard kept this choice for itself up to iPhone 3.12, where the app could not see it.
    public func takeOverKeyboardFeedback(from keyboard: UserDefaults) {
        let old = "keyboardHaptics"
        guard let choice = keyboard.object(forKey: old) as? Bool else { return }
        if getSetting(Self.keyboardFeedbackSetting) == nil {
            do { try setKeyboardFeedback(choice) } catch { return } // The next time the keyboard opens.
        }
        keyboard.removeObject(forKey: old)
    }
}

/// Apple's own sounds for a recording that starts and one that stops. They follow the ring switch.
/// The choice is read ahead of time. While it is off, a start plays nothing, reads nothing and waits for nothing.
@MainActor
public final class InteractionSounds {
    public enum Sound: SystemSoundID, Sendable { case start = 1113, stop = 1114 }

    public private(set) var isOn = false
    private let play: @MainActor (Sound) -> Void
    private let wait: @MainActor () async -> Void

    public convenience init() {
        // The start sound has died away after this long.
        self.init(play: { AudioServicesPlaySystemSound($0.rawValue) }, wait: { try? await Task.sleep(for: .milliseconds(250)) })
    }

    init(play: @escaping @MainActor (Sound) -> Void, wait: @escaping @MainActor () async -> Void) {
        self.play = play
        self.wait = wait
    }

    public func load(from database: FlowDatabase?) { isOn = database?.hasInteractionSounds == true }

    /// The microphone opens after this, so the sound is never in the recording, where it would hide that nothing was said.
    public func beforeStart() async {
        guard isOn else { return }
        play(.start)
        await wait()
    }

    /// After the microphone is closed. Only when the person stopped it and it is kept: a call, the time limit,
    /// Cancel and a recording without speech stay silent.
    public func afterStop(asked: Bool, kept: Bool) { if isOn, asked, kept { play(.stop) } }
}
