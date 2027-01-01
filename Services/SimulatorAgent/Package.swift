// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "SimulatorAgent",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "sim-agent", targets: ["sim-agent"])
    ],
    targets: [
        // Apple の非公開フレームワーク（CoreSimulator）を実行時に読む Objective-C の層
        .target(
            name: "SimBridge",
            path: "Sources/SimBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOSurface")
            ]
        ),
        .executableTarget(name: "sim-agent", dependencies: ["SimBridge"], path: "Sources/sim-agent"),
        .testTarget(name: "sim-agentTests", dependencies: ["sim-agent"], path: "Tests/sim-agentTests")
    ]
)
