// swift-tools-version: 6.2
// (6.2 is the minimum that knows .iOS(.v26); Xcode 26.6 / Swift 6.3.3 on this Mac.)
import PackageDescription

// Foundation-only. Consumed by BOTH mac-app and the iOS app + keyboard extension,
// so nothing here may import UIKit/AppKit or touch extension-unsafe API.
let package = Package(
    name: "PersonalFlowContracts",
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "PersonalFlowContracts", targets: ["PersonalFlowContracts"])
    ],
    targets: [
        .target(name: "PersonalFlowContracts"),
        // The golden fixtures in contracts/fixtures/ are the cross-language canon
        // (docs/CONTRACTS.md). The tests locate them from #filePath and read the real
        // files rather than a bundled copy, so a fixture edit can never silently drift
        // away from what Swift validates.
        .testTarget(
            name: "PersonalFlowContractsTests",
            dependencies: ["PersonalFlowContracts"]
        )
    ]
)
