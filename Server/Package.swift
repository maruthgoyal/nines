// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "nines-server",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KeyServer"),
        .executableTarget(name: "nines-server", dependencies: ["KeyServer"]),
        .testTarget(name: "KeyServerTests", dependencies: ["KeyServer"]),
    ],
    swiftLanguageModes: [.v5]
)
