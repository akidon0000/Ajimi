// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Hidouzo",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Simulator の画面、指、キーのやり取り（ADR 0033）。Apple の非公開の仕組みを使うので、確かめた版に固定する
        .package(url: "git@github.com:akidon0000/ax-simulator.git", revision: "92f8d4be4bed816aa8e5aad9c4d472903a6da8d5")
    ],
    targets: [
        // 画面を持たない処理。リンクの読み取り、受け取り、解凍、simctl
        .target(name: "HidouzoKit"),
        .executableTarget(name: "Hidouzo", dependencies: ["HidouzoKit", .product(name: "AXSimCore", package: "ax-simulator")]),
        .testTarget(name: "HidouzoKitTests", dependencies: ["HidouzoKit"])
    ]
)
