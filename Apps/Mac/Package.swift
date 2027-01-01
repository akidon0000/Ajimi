// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Ajimi",
    platforms: [.macOS(.v15)],
    targets: [
        // Apple の非公開フレームワークを実行時に読む Objective-C の層（ADR 0037）
        .target(
            name: "AXSimBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOSurface")
            ]
        ),
        // 読み上げ順、読み上げ文、監査、保存データの読み出し。アプリと MCP で共有する
        .target(name: "AXSimCore", dependencies: ["AXSimBridge"]),
        // Cursor や Claude Code から使う MCP サーバー（stdio）
        .executableTarget(name: "axsim-mcp", dependencies: ["AXSimCore"], path: "Sources/AXSimMCP"),
        // 画面を持たない処理。リンクの読み取り、受け取り、解凍、simctl
        .target(name: "AjimiKit"),
        .executableTarget(name: "Ajimi", dependencies: ["AjimiKit", "AXSimCore"]),
        .testTarget(name: "AjimiTests", dependencies: ["Ajimi", "AjimiKit"]),
        .testTarget(name: "AjimiKitTests", dependencies: ["AjimiKit"]),
        .testTarget(name: "AXSimCoreTests", dependencies: ["AXSimCore"])
    ]
)
