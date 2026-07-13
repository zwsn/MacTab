// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacTabCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MacTabCore", targets: ["MacTabCore"]),
    ],
    targets: [
        .target(name: "MacTabCore"),
        .testTarget(name: "MacTabCoreTests", dependencies: ["MacTabCore"]),
    ]
)
