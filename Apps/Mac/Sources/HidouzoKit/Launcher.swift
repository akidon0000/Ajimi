import Foundation

public enum Step: Int, CaseIterable, Sendable {
    case download, boot, install, launch
    public var title: String {
        switch self {
        case .download: "アプリを受け取る"
        case .boot: "Simulator を起動する"
        case .install: "アプリを入れる"
        case .launch: "アプリを開く"
        }
    }
}

/// 受け取りから起動まで
public struct Launcher: Sendable {
    private let command: any CommandRunning
    private let downloader: Downloader

    public init(command: any CommandRunning = Command(), downloader: Downloader = Downloader()) {
        self.command = command
        self.downloader = downloader
    }

    /// `present` は、起動した端末の画面を出す。アプリを入れる前に呼ぶ
    public func open(
        _ request: OpenRequest, preferredDevice: String?,
        present: @Sendable (Device) async throws -> Void, onStep: @Sendable (Step) async -> Void
    ) async throws -> Device {
        let work = FileManager.default.temporaryDirectory.appending(path: "hidouzo-\(UUID().uuidString)")
        let (zip, unpacked) = (work.appending(path: "app.zip"), work.appending(path: "unpacked"))
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        await onStep(.download)
        try await downloader.download(request, to: zip)
        _ = try await command.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        let app = try AppBundle(in: unpacked)

        await onStep(.boot)
        let simulator = Simulator(command: command)
        let device = try await Simulator.choose(from: simulator.devices(), preferred: preferredDevice, minimumOS: app.minimumOS)
        try await simulator.boot(device)
        try await present(device)

        await onStep(.install)
        try await simulator.install(app, on: device)
        await onStep(.launch)
        try await simulator.launch(app, on: device)
        return device
    }
}
