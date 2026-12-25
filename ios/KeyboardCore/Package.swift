// swift-tools-version: 6.2
import PackageDescription

// Extension-safe keyboard, swipe typing, and WebKit microphone capture.
let package = Package(
    name: "KeyboardCore",
    // The macOS target exercises typing and audio logic without a simulator.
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
            resources: [.copy("Resources/english-context.tsv"),
                        .copy("Resources/english-swipe-lexicon.tsv"), .copy("Resources/english-words.tsv"), .copy("Resources/english-pairs.tsv"), .copy("Resources/wordfreq-NOTICE.md"),
                        .copy("Resources/emoji.tsv"), .copy("Resources/Unicode-LICENSE.txt")]
        ),
        .testTarget(name: "KeyboardCoreTests", dependencies: ["KeyboardCore"])
    ]
)
