// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "DeployHub",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "DeployHub", path: "Sources/DeployHub"),
        .testTarget(name: "DeployHubTests", dependencies: ["DeployHub"], path: "Tests/DeployHubTests"),
    ]
)
