import Darwin
import Foundation

/// カメラの映像を、シミュレーターの中のアプリへ渡す共有メモリ。
/// 一時ファイルを `mmap` した 2 枚のバッファで、書く側（Ajimi）が新しいほうへ書いてから `latest` を切り替え、
/// 読む側（差し込んだ dylib）は `latest` のほうを読む。画像は BGRA で、縦向き（幅 × 高さ）に決まった大きさにそろえる。
public final class CameraFrameFile: @unchecked Sendable {
    public static let path = "/tmp/dev.akidon0000.axsim/camera.bin"
    public static let width = 720
    public static let height = 1280
    static let headerSize = 64
    static let magic: UInt32 = 0x4D43_5841 // "AXCM"

    private let lock = NSLock()
    private let base: UnsafeMutableRawPointer
    private let size: Int

    public static var frameBytes: Int { width * height * 4 }

    public init?() {
        size = Self.headerSize + 2 * Self.frameBytes
        try? FileManager.default.createDirectory(atPath: (Self.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let descriptor = open(Self.path, O_RDWR | O_CREAT, 0o666)
        guard descriptor >= 0, ftruncate(descriptor, off_t(size)) == 0 else { return nil }
        let mapped = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0)
        close(descriptor)
        guard let mapped, mapped != MAP_FAILED else { return nil }
        base = mapped
        header[0] = Self.magic
        header[1] = UInt32(Self.width)
        header[2] = UInt32(Self.height)
        header[3] = 0
    }

    deinit {
        header[3] = 0
        munmap(base, size)
    }

    /// 先頭の 16 バイト（magic、幅、高さ、動作中か）と、その後ろの `latest`（`header[6]`）、通し番号（`header[4...5]`）。
    private var header: UnsafeMutablePointer<UInt32> {
        base.assumingMemoryBound(to: UInt32.self)
    }

    /// アプリへ映像を出すか。false の間は、差し込んだ dylib は何もしない（元のカメラの動き）。
    public var isActive: Bool {
        get { lock.withLock { header[3] != 0 } }
        set { lock.withLock { header[3] = newValue ? 1 : 0 } }
    }

    /// 1 枚書く。`source` は `bytesPerRow` の BGRA で、幅と高さは `width` と `height` に合わせてあること。
    public func write(_ source: UnsafeRawPointer, bytesPerRow: Int) {
        lock.withLock {
            let next = header[6] ^ 1
            let destination = base + Self.headerSize + Int(next) * Self.frameBytes
            let rowBytes = Self.width * 4
            for row in 0..<Self.height {
                memcpy(destination + row * rowBytes, source + row * bytesPerRow, rowBytes)
            }
            header[6] = next
            let sequence = UnsafeMutableRawPointer(header + 4).assumingMemoryBound(to: UInt64.self)
            sequence.pointee += 1
        }
    }
}

/// シミュレーターの中のアプリが、いまカメラを使っているかの目印。
/// 差し込んだ dylib が、セッションが動いている間、決まった間隔で時刻（`CLOCK_UPTIME_RAW` のナノ秒）を書く。
/// Ajimi はこれを見て、アプリがカメラを使っている間だけ、Mac のカメラを動かす。
public enum CameraUseFile {
    public static let path = "/tmp/dev.akidon0000.axsim/camera-use.bin"

    /// 最後に書かれてから何秒たったか。まだ一度も書かれていなければ nil。
    public static func age() -> Double? {
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var value: UInt64 = 0
        guard pread(descriptor, &value, MemoryLayout<UInt64>.size, 0) == MemoryLayout<UInt64>.size, value > 0 else { return nil }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return now > value ? Double(now - value) / 1_000_000_000 : 0
    }

    /// 古い時刻を消す（前の実行の名残で、使っていないのに使っていると見ないため）。
    public static func reset() {
        let descriptor = open(path, O_RDWR | O_CREAT, 0o666)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var zero: UInt64 = 0
        _ = pwrite(descriptor, &zero, MemoryLayout<UInt64>.size, 0)
    }
}
