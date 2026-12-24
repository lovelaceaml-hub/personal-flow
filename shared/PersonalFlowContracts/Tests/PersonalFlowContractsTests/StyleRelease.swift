@testable import PersonalFlowContracts
import Testing

/// Runs tests with these styles released. Without it, tests see what this device offers today.
struct StylesReleased: SuiteTrait, TestTrait, TestScoping {
    let ids: Set<String>
    /// The styles that only one kind of device has released.
    var differing: Set<String> = []
    var isRecursive: Bool { true }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await ToneProfile.$released.withValue(ids) { try await ToneProfile.$differing.withValue(differing) { try await function() } }
    }
}

extension Trait where Self == StylesReleased {
    /// The same on every device.
    static var allStylesReleased: Self { Self(ids: ToneProfile.rewriting) }
    static var noStylesReleased: Self { Self(ids: []) }
    /// The Mac's list as it ships, next to an iPhone with its own.
    static var stylesOnMac: Self { Self(ids: ToneProfile.releasedOnMac, differing: ToneProfile.releasedOnMac.symmetricDifference(ToneProfile.releasedOnPhone)) }
}
