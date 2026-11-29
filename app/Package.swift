// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Handzoff",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "HandzoffCore", path: "Sources/HandzoffCore"),
        .executableTarget(name: "handzoff-app", dependencies: ["HandzoffCore"], path: "Sources/HandzoffApp"),
        .executableTarget(name: "icon-gen", path: "Sources/icon-gen"),
        .executableTarget(name: "test-core", dependencies: ["HandzoffCore"], path: "Tests/HandzoffCoreTests")
    ]
)
