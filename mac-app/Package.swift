// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PersonalFlowMac",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PersonalFlowCore", targets: ["PersonalFlowCore"]),
        .executable(name: "PersonalFlowMenuBar", targets: ["PersonalFlowMenuBar"])
    ],
    dependencies: [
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
                "PersonalFlowCore",
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")
            ]
        ),
        .testTarget(
            name: "PersonalFlowCoreTests",
            dependencies: [
                "PersonalFlowCore",
                .product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")
            ]
        )
    ]
)
