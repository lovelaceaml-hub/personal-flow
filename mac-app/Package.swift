// swift-tools-version: 6.2
// (6.2 matches shared/PersonalFlowContracts — Xcode 26.6 / Swift 6.3.3 on this Mac.)
import PackageDescription

// PLAN.md repo-skeleton rule: ALL testable logic lives in `PersonalFlowCore`, and the
// executable is a thin AppKit shell that only wires Core to the OS. That split is what
// lets `swift test` prove the dictation rules with no microphone, no daemon, no network
// and no signed bundle — the OS-touching code that cannot be unit tested is deliberately
// kept small enough to review by eye and to verify by hand from docs/CHECKLISTS.md.
let package = Package(
    name: "PersonalFlowMac",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PersonalFlowCore", targets: ["PersonalFlowCore"]),
        .executable(name: "PersonalFlowMenuBar", targets: ["PersonalFlowMenuBar"])
    ],
    targets: [
        // Foundation-only on purpose: no AppKit, no AVFoundation. A test must never be
        // able to touch the real NSPasteboard or the real microphone by accident.
        .target(name: "PersonalFlowCore"),
        .executableTarget(name: "PersonalFlowMenuBar", dependencies: ["PersonalFlowCore"]),
        // Reads the REAL golden fixtures in contracts/fixtures/ via #filePath — same
        // technique as shared/PersonalFlowContracts, so Swift can never drift from the
        // canon that Python also validates.
        .testTarget(name: "PersonalFlowCoreTests", dependencies: ["PersonalFlowCore"])
    ]
)
