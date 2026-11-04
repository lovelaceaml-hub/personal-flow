import Foundation

/// Pure launch policy shared by the executable and tests. A missing or invalid profile
/// must reach the executable's exit-78 path without falling back to production settings.
public enum StartupDecision: Sendable, Equatable {
    case start(ClientProfile)
    case refuse

    public static func from(profile: ClientProfile?) -> StartupDecision {
        guard let profile else { return .refuse }
        return .start(profile)
    }
}
