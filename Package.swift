// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "vellumine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Vellumine", targets: ["Vellumine"]),
        .executable(name: "vellumine", targets: ["VellumineCLI"]),
    ],
    targets: [
        .target(name: "Vellumine"),
        .executableTarget(name: "VellumineCLI", dependencies: ["Vellumine"]),
        .testTarget(name: "VellumineTests", dependencies: ["Vellumine"]),
    ],
    swiftLanguageModes: [.v6]
)
