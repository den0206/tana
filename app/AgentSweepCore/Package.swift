// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgentSweepCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AgentSweepCore", targets: ["AgentSweepCore"])
    ],
    targets: [
        .target(name: "AgentSweepCore", resources: [.process("Resources")]),
        .testTarget(name: "AgentSweepCoreTests", dependencies: ["AgentSweepCore"]),
    ],
    swiftLanguageModes: [.v6]
)
