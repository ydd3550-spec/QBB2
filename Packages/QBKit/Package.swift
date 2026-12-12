// swift-tools-version:6.0
import PackageDescription

// Audit 7: Swift 6 tools, still Swift 5 language mode, with complete concurrency checking turned on for QBKit
// (data-race findings show as warnings and are fixed commit by commit before the move to Swift 6 mode).
let package = Package(
    name: "QBKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "QBKit", targets: ["QBKit"])],
    targets: [
        .target(name: "QBKit", swiftSettings: [.enableUpcomingFeature("StrictConcurrency")]),
        .testTarget(name: "QBKitTests", dependencies: ["QBKit"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v5]
)
