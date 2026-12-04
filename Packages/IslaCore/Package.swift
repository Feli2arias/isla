// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IslaCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "IslaCore", targets: ["IslaCore"])],
    targets: [
        .target(name: "IslaCore"),
        .testTarget(name: "IslaCoreTests", dependencies: ["IslaCore"]),
    ],
    swiftLanguageModes: [.v5]
)
