// swift-tools-version: 6.2
import PackageDescription

// Foundation + CryptoKit + Security + SQLite3. Consumed by mac-app, ios/AppCore,
// ios/KeyboardCore, and PersonalFlowWidgets, so nothing here may import UIKit/AppKit
// or touch extension-unsafe API (APPLICATION_EXTENSION_API_ONLY = YES).
let package = Package(
    name: "PersonalFlowContracts",
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "PersonalFlowContracts", targets: ["PersonalFlowContracts"])
    ],
    targets: [
        .target(
            name: "PersonalFlowContracts",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "PersonalFlowContractsTests",
            dependencies: ["PersonalFlowContracts"]
        )
    ]
)
