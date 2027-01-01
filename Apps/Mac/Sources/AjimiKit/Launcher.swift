import Foundation

public enum Step: Int, CaseIterable, Sendable {
    case download, boot, install, launch
}

/// 受け取って解凍したアプリ。使い終わると、置き場ごと消える
public final class FetchedApp: Sendable {
    public let bundle: AppBundle
    private let folder: URL

    init(bundle: AppBundle, folder: URL) {
        self.bundle = bundle
        self.folder = folder
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// 受け取りから起動まで
public struct Launcher: Sendable {
    private let command: any CommandRunning
    private let downloader: Downloader
    private let simulator: Simulator

    public init(command: any CommandRunning = Command(), downloader: Downloader = Downloader()) {
        self.command = command
        self.downloader = downloader
        simulator = Simulator(command: command)
    }

    /// `onProgress` は、受け取った割合（0〜1）
    public func fetch(_ source: BuildSource, token: String? = nil, onProgress: @escaping @Sendable (Double) -> Void) async throws -> FetchedApp {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ajimi-\(UUID().uuidString)")
        let (zip, unpacked) = (folder.appending(path: "app.zip"), folder.appending(path: "unpacked"))
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        do {
            try await downloader.download(source, token: token, to: zip, onProgress: onProgress)
            _ = try await command.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            try FileManager.default.removeItem(at: zip)
            // GitHub は成果物をもう一度 zip にするので、中の app.zip も解凍する
            let inner = unpacked.appending(path: "app.zip")
            if FileManager.default.fileExists(atPath: inner.path) {
                _ = try await command.run("/usr/bin/ditto", ["-x", "-k", inner.path, unpacked.path])
                try FileManager.default.removeItem(at: inner)
            }
            return try FetchedApp(bundle: AppBundle(in: unpacked), folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// `present` は、端末の画面を出す。起動画面から見せるため、起動が終わる前に呼ぶ
    public func run(
        _ app: FetchedApp, on device: Device,
        present: @Sendable () async throws -> Void, onBooted: @Sendable () async -> Void, onStep: @Sendable (Step) async -> Void
    ) async throws {
        guard device.supports(app.bundle) else { throw AjimiError("このアプリには iOS \(app.bundle.minimumOS) 以上が要ります。\(device.name) は iOS \(device.osVersion) です。") }
        await onStep(.boot)
        try await simulator.startBooting(device)
        try await present()
        try await simulator.waitUntilBooted(device)
        await onBooted()
        await onStep(.install)
        try await simulator.install(app.bundle, on: device)
        await onStep(.launch)
        try await simulator.launch(app.bundle, on: device)
    }
}
