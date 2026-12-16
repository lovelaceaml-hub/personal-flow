// swift-tools-version: 6.2
import PackageDescription

// Only the containing applications may start an audio engine, never the extensions.
let package = Package(
    name: "MicrophoneDiagnostics",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "MicrophoneDiagnostics", targets: ["MicrophoneDiagnostics"])],
    dependencies: [.package(path: "../PersonalFlowContracts")],
    targets: [
        .target(name: "MicrophoneDiagnostics", dependencies: [
            .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")
        ])
    ]
)
