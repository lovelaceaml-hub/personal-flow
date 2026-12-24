@testable import PersonalFlowContracts
import Testing

/// Runs tests with these styles released. Without it, tests see what this device offers today.
struct StylesReleased: SuiteTrait, TestTrait, TestScoping {
    let ids: Set<String>
    var isRecursive: Bool { true }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await ToneProfile.$released.withValue(ids) { try await function() }
    }
}

extension Trait where Self == StylesReleased {
    static var allStylesReleased: Self { Self(ids: ToneProfile.rewriting) }
    /// The iPhone today, and the Mac before 2.14.
    static var noStylesReleased: Self { Self(ids: []) }
    /// The Mac's list as it ships.
    static var stylesOnMac: Self { Self(ids: ToneProfile.releasedOnMac) }
}
