// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AstrCopy",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AstrCopy"),
        .testTarget(name: "AstrCopyTests", dependencies: ["AstrCopy"]),
    ]
)
