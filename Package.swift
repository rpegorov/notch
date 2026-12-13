// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Notch",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Notch"),
        .testTarget(name: "NotchTests", dependencies: ["Notch"])
    ]
)
