import Foundation
import PersonalFlowContracts

/// Whether the keyboard is actually usable, answered from the app.
///
/// The app cannot ask iOS this directly. `hasFullAccess` is readable only from inside the
/// extension, and there is no API for "is my keyboard installed". So two signals are
/// combined, and neither is trusted on its own:
///
/// 1. **`keyboard-state.json`** — written by the keyboard itself. Its existence is proof the
///    keyboard ran *and* had Full Access, because without Full Access it could not write to
///    the shared container at all. It is the strong signal, and it is the only one that can
///    say whether the shared Keychain group survived signing.
/// 2. **`AppleKeyboards`** — the system list of installed keyboards. It tells "added but no
///    Full Access" apart from "never added", which changes what Anthony is asked to do.
///
/// Phase 3 had none of this: a keyboard that was not set up produced silence in the app and
/// a mic key that did nothing on the keyboard. This is the "Finish setup" card's evidence.
public struct KeyboardSetupStatus: Sendable, Equatable {

    public enum Step: Sendable, Equatable {
        case addTheKeyboard
        case allowFullAccess
        /// It is installed and has Full Access, but it could not read the device token.
        /// Almost always the shared Keychain access group missing from the signature —
        /// which reads to a person as "not paired", and is not.
        case keyboardCannotSeeThePairing
        case ready
    }

    public let step: Step
    public let lastSeen: Date?
    public let memorySummary: String?

    public var isReady: Bool { step == .ready }

    public var title: String {
        switch step {
        case .addTheKeyboard: return "Add the Personal Flow keyboard"
        case .allowFullAccess: return "Turn on Allow Full Access"
        case .keyboardCannotSeeThePairing: return "The keyboard can't see your pairing"
        case .ready: return "Keyboard ready"
        }
    }

    public var detail: String {
        switch step {
        case .addTheKeyboard:
            return "Settings › General › Keyboard › Keyboards › Add New Keyboard… › Personal Flow. "
                 + "Then tap it and turn on Allow Full Access."
        case .allowFullAccess:
            return "Settings › General › Keyboard › Keyboards › Personal Flow › Allow Full Access. "
                 + "Without it the keyboard still types, but it cannot reach your Mac."
        case .keyboardCannotSeeThePairing:
            return "This iPhone is paired, but the keyboard cannot read the pairing. "
                 + "Reinstalling the app usually fixes it — the shared Keychain permission "
                 + "is granted when the app is signed."
        case .ready:
            return "Tap the Personal Flow keyboard's Start button in any app and speak."
        }
    }

    /// The keyboard's bundle id, as it appears in the system keyboard list.
    static let keyboardBundleID = "com.anthony.personalflow.keyboard"

    /// `container` is injectable purely so the decision table below can be tested with
    /// `swift test` on the Mac. Everything it decides is a sentence Anthony reads and acts
    /// on, and "which of these four is he told" is exactly the kind of thing that drifts
    /// silently when it can only be checked by holding a phone.
    public static func current(
        isPaired: Bool,
        defaults: UserDefaults = .standard,
        container: URL? = AppGroup.containerURL()
    ) -> KeyboardSetupStatus {
        let installed = (defaults.object(forKey: "AppleKeyboards") as? [String])?
            .contains(keyboardBundleID)

        guard let container,
              let envelope = try? AppGroupIO.read(
                  KeyboardStatePayload.self, from: AppGroup.keyboardStateURL(container: container)
              )
        else {
            // No file. Either the keyboard was never added, or it was added without Full
            // Access — it cannot write here in that case, which is exactly why its silence
            // is informative rather than ambiguous.
            return KeyboardSetupStatus(
                step: installed == true ? .allowFullAccess : .addTheKeyboard,
                lastSeen: nil, memorySummary: nil
            )
        }

        let payload = envelope.payload
        let summary = String(
            format: "%.1f MB used, %.1f MB available", payload.memoryUsedMB, payload.memoryAvailableMB
        )

        if !payload.hasFullAccess {
            return KeyboardSetupStatus(step: .allowFullAccess, lastSeen: payload.seenAt, memorySummary: summary)
        }
        // Only meaningful once the Mac has actually paired this phone. Before that, "the
        // keyboard cannot see the pairing" would be true and useless.
        if isPaired && !payload.canReadCredentials {
            return KeyboardSetupStatus(
                step: .keyboardCannotSeeThePairing, lastSeen: payload.seenAt, memorySummary: summary
            )
        }
        return KeyboardSetupStatus(step: .ready, lastSeen: payload.seenAt, memorySummary: summary)
    }
}
