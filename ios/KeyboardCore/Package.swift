// swift-tools-version: 6.2
import PackageDescription

// The EXTENSION-SAFE core. Named "KeyboardCore" in the plan skeleton as "the local package
// pinning the keyboard dependency" — after the Phase 0B licence verdict there IS no third
// party dependency, so it holds OUR native QWERTY instead. Same location, same freeze rules.
//
// Phase 3B widened it. The keyboard is now the primary dictation client — it records and
// uploads on its own, with no app trip — so everything that path needs lives here:
// credentials, the daemon endpoint, the HTTP client, the durable spool, the recorder and
// the audio format. `ios/AppCore` (app-only, full UIKit) depends on THIS package and
// re-exports it, rather than the other way round.
//
// Extension-safe by construction: nothing here may touch UIApplication or any other API
// unavailable to app extensions (enforced by APPLICATION_EXTENSION_API_ONLY on the target).
// The one thing that is still forbidden here, absolutely, is ML — a keyboard extension has
// the tightest memory budget in the system (PLAN.md Phase 3B: "no ML in the keyboard, ever").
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
            dependencies: [.product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")],
            // No -application-extension here: setting it as an unsafeFlag builds this
            // target as a distinct module variant that Xcode then cannot match against its
            // dependency, and the build fails to resolve PersonalFlowContracts. The rule is
            // enforced where it belongs instead — APPLICATION_EXTENSION_API_ONLY = YES in
            // Config/Keyboard.xcconfig, which Xcode propagates to every package target the
            // extension links.
            resources: [.copy("Resources/english-swipe-lexicon.tsv"), .copy("Resources/wordfreq-NOTICE.md")]
        ),
        .testTarget(name: "KeyboardCoreTests", dependencies: ["KeyboardCore"])
    ]
)
