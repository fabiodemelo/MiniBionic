// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiniBionic",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MiniBionicCore"),
        .executableTarget(name: "MiniBionic", dependencies: ["MiniBionicCore"]),
        .testTarget(name: "MiniBionicCoreTests", dependencies: ["MiniBionicCore"]),
    ]
)
