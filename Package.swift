// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mmo7",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(name: "mmo7", path: "Sources/mmo7")
    ]
)
