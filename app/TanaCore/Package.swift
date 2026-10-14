// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TanaCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "TanaCore", targets: ["TanaCore"])
    ],
    targets: [
        .target(name: "TanaCore", resources: [.process("Resources")]),
        .testTarget(name: "TanaCoreTests", dependencies: ["TanaCore"]),
    ],
    swiftLanguageModes: [.v6]
)
