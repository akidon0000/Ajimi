// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Hidouzo",
    platforms: [.macOS(.v14)],
    targets: [
        // 画面を持たない処理。リンクの読み取り、受け取り、解凍、simctl
        .target(name: "HidouzoKit"),
        .executableTarget(name: "Hidouzo", dependencies: ["HidouzoKit"]),
        .testTarget(name: "HidouzoKitTests", dependencies: ["HidouzoKit"])
    ]
)
