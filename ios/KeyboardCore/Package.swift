// swift-tools-version: 6.2
import PackageDescription

// Keyboard-extension logic. Named "KeyboardCore" in the plan skeleton as "the local package
// pinning the keyboard dependency" — after the Phase 0B licence verdict there IS no third
// party dependency, so it holds OUR native QWERTY instead. Same location, same freeze rules.
//
// Extension-safe by construction: nothing here may touch UIApplication or any other API
// unavailable to app extensions (enforced by APPLICATION_EXTENSION_API_ONLY on the target).
let package = Package(
    name: "KeyboardCore",
    // macOS is listed ONLY so the pure logic (layout, shift, insert policy, envelope
    // handling) can be tested with `swift test` on the Mac with no simulator, exactly as
    // the plan's test architecture requires. UIKit-dependent files are #if-guarded.
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "KeyboardCore", targets: ["KeyboardCore"])
    ],
    dependencies: [
        .package(path: "../../shared/PersonalFlowContracts")
    ],
    targets: [
        .target(
            name: "KeyboardCore",
            dependencies: [.product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")]
            // No -application-extension here: setting it as an unsafeFlag builds this
            // target as a distinct module variant that Xcode then cannot match against its
            // dependency, and the build fails to resolve PersonalFlowContracts. The rule is
            // enforced where it belongs instead — APPLICATION_EXTENSION_API_ONLY = YES in
            // Config/Keyboard.xcconfig, which Xcode propagates to every package target the
            // extension links.
        ),
        .testTarget(name: "KeyboardCoreTests", dependencies: ["KeyboardCore"])
    ]
)
