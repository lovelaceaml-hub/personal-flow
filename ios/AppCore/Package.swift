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
        .package(path: "../../shared/PersonalFlowContracts")
    ],
    targets: [
        .target(
            name: "AppCore",
            dependencies: [.product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")]
        ),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore"]),
        // Mac-only verification harness, run by scripts/verify-iphone-path.sh. It drives
        // the SHIPPING client against the real daemon over the real tailnet proxy, so the
        // upload path is proven by something other than a stub. Xcode links only the
        // AppCore library product, so nothing here reaches the phone.
        .executableTarget(name: "VerifyPhonePath", dependencies: ["AppCore"])
    ]
)
