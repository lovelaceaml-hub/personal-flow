// swift-tools-version: 6.2
import PackageDescription

// Container-app logic. Lives in a local package so the frozen ios/PersonalFlow.xcodeproj
// never needs editing to add or change a source file.
let package = Package(
    name: "AppCore",
    // macOS is listed ONLY so the pure logic — credentials, endpoint parsing, the durable
    // spool, the HTTP client against a stub transport — can be tested with `swift test` on
    // the Mac with no simulator and no live daemon, exactly as PLAN.md's test architecture
    // requires. Everything that touches AVFoundation, Speech or UIKit is `#if os(iOS)`.
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "AppCore", targets: ["AppCore"])
    ],
    dependencies: [
        .package(path: "../../shared/PersonalFlowContracts"),
        // Phase 3B inverted this. KeyboardCore is no longer "the keyboard's package" — it
        // is the EXTENSION-SAFE core, and the keyboard is now the primary dictation client,
        // so the credentials, endpoint, HTTP client, spool, recorder and audio format live
        // there and the app links them from there. The alternative was a fourth local
        // package, which would have meant editing the frozen pbxproj to register it;
        // KeyboardCore is already registered, so this direction costs no project churn.
        .package(path: "../KeyboardCore")
    ],
    targets: [
        .target(
            name: "AppCore",
            dependencies: [
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts"),
                .product(name: "KeyboardCore", package: "KeyboardCore")
            ]
        ),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore"]),
        // Mac-only verification harness, run by scripts/verify-iphone-path.sh. It drives
        // the SHIPPING client against the real daemon over the real tailnet proxy, so the
        // upload path is proven by something other than a stub. Xcode links only the
        // AppCore library product, so nothing here reaches the phone.
        .executableTarget(name: "VerifyPhonePath", dependencies: ["AppCore"])
    ]
)
