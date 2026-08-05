// swift-tools-version: 6.2
import PackageDescription

// Container-app logic for the Phase 0B feasibility gates. Lives in a local package so the
// frozen ios/PersonalFlow.xcodeproj never needs editing to add or change a source file.
let package = Package(
    name: "AppCore",
    platforms: [.iOS(.v26)],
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
        )
    ]
)
