// 標準入力の JPEG を、CameraAgent.m が読む共有ファイルに書く（試作）。
// 入力は [長さ UInt32 リトルエンディアン][JPEG] の繰り返し。使い方: camera-writer <共有ファイル>
import CoreGraphics
import Foundation
import ImageIO

let width = 720, height = 1280, header = 64
let frameBytes = width * height * 4, size = header + 2 * frameBytes
let descriptor = open(CommandLine.arguments[1], O_RDWR | O_CREAT, 0o600)
guard descriptor >= 0, ftruncate(descriptor, off_t(size)) == 0,
      let base = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), base != MAP_FAILED else { exit(1) }
let fields = base.assumingMemoryBound(to: UInt32.self) // magic, 幅, 高さ, 動作中, 通し番号（64 ビット）, 新しいほう

/// 2 枚のうち、アプリが読んでいないほうに描いてから切り替える
func write(_ draw: (CGContext) -> Void) {
    let next = fields[6] ^ 1
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let context = CGContext(data: base + header + Int(next) * frameBytes, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else { return }
    draw(context)
    context.flush()
    OSMemoryBarrier()
    fields[6] = next
}

fields[0] = 0x4D43_5841
fields[1] = UInt32(width)
fields[2] = UInt32(height)
// 映像が届くまでは、暗い灰色を映す
write { $0.setFillColor(gray: 0.2, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
fields[3] = 1

let input = FileHandle.standardInput
func read(_ count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        guard let part = try? input.read(upToCount: count - data.count), !part.isEmpty else { return nil }
        data.append(part)
    }
    return data
}
while let prefix = read(4) {
    let length = prefix.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
    guard length < 4_000_000, let jpeg = read(length) else { break }
    autoreleasepool {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        // 縦横の比が違うときは、はみ出させて埋める
        let scale = max(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let w = Double(image.width) * scale, h = Double(image.height) * scale
        write { $0.interpolationQuality = .low; $0.draw(image, in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2, width: w, height: h)) }
    }
}
fields[3] = 0
