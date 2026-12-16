// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AppCore",
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [.library(name: "AppCore", targets: ["AppCore"])],
    dependencies: [
        .package(path: "../../shared/MicrophoneDiagnostics"),
        .package(path: "../../shared/PersonalFlowContracts"),
        .package(path: "../KeyboardCore")
    ],
    targets: [
        .target(
            name: "AppCore",
            dependencies: [
                .product(name: "MicrophoneDiagnostics", package: "MicrophoneDiagnostics"),
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts"),
                .product(name: "KeyboardCore", package: "KeyboardCore")
            ]
        ),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore"])
    ]
)
