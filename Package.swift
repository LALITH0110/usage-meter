// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UsageMeter",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "UsageMeter"),
        .testTarget(name: "UsageMeterTests", dependencies: ["UsageMeter"], resources: [.copy("Samples")]),
    ],
    swiftLanguageModes: [.v5]
)
