// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hoot-Up",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Hoot-Up", targets: ["HootUp"]),
        .executable(name: "HootUpCLI", targets: ["HootUpCLI"])
    ],
    targets: [
        .target(name: "HootUpKit"),
        .executableTarget(name: "HootUp", dependencies: ["HootUpKit"]),
        .executableTarget(name: "HootUpCLI", dependencies: ["HootUpKit"]),
        .executableTarget(name: "HootUpRelaunch", dependencies: ["HootUpKit"]),
        .executableTarget(name: "Check", dependencies: ["HootUpKit"]),
        .testTarget(name: "HootUpKitTests", dependencies: ["HootUpKit"]),
        .testTarget(name: "HootUpTests", dependencies: ["HootUp", "HootUpKit"]),
        .testTarget(name: "HootUpCLITests", dependencies: ["HootUpCLI", "HootUpKit"])
    ]
)
