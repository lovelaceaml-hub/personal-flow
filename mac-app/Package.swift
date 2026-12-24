// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PersonalFlowMac",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PersonalFlowCore", targets: ["PersonalFlowCore"]),
        .executable(name: "PersonalFlowMenuBar", targets: ["PersonalFlowMenuBar"]),
        .executable(name: "PersonalFlowMCP", targets: ["PersonalFlowMCP"])
    ],
    dependencies: [
        .package(path: "../shared/MicrophoneDiagnostics"),
        .package(path: "../shared/PersonalFlowContracts")
    ],
    targets: [
        .target(
            name: "PersonalFlowCore",
            dependencies: [.product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")]
        ),
        .executableTarget(
            name: "PersonalFlowMenuBar",
            dependencies: [
                .product(name: "MicrophoneDiagnostics", package: "MicrophoneDiagnostics"),
                "PersonalFlowCore",
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")
            ]
        ),
        .executableTarget(name: "PersonalFlowMCP", dependencies: ["PersonalFlowCore"]),
        .testTarget(
            name: "PersonalFlowCoreTests",
            dependencies: [
                "PersonalFlowCore",
                "PersonalFlowMenuBar",
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")
            ]
        )
    ]
)
