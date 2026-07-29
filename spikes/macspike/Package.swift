// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FlowSpike",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "FlowSpike", path: "Sources/FlowSpike")
    ]
)
