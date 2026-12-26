// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SafeCopy",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SafeCopy"),
        .testTarget(name: "SafeCopyTests", dependencies: ["SafeCopy"]),
    ]
)
