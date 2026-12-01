// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "QBKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "QBKit", targets: ["QBKit"])],
    targets: [
        .target(name: "QBKit"),
        .testTarget(name: "QBKitTests", dependencies: ["QBKit"], resources: [.copy("Fixtures")])
    ]
)
