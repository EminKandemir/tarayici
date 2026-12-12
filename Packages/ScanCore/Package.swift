// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScanCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ScanCore", targets: ["ScanCore"])
    ],
    targets: [
        .target(name: "ScanCore"),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"])
    ]
)
