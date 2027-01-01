import CoreGraphics
import Foundation

/// 画面の画素から、要素の文字色と背景色のコントラスト比を推定する（WCAG 2.x の式）。
///
/// やり方: 要素の矩形の色を量子化して数え、いちばん多い色を背景とする。
/// 背景と見分けられる画素（比 1.25 以上）を背景との比の大きい順に並べ、上位 10% の位置の色を文字色とみなす。
/// 文字の芯は濃く、縁のアンチエイリアスは中間色になる。区切り線のような薄い色は比が小さいので文字色に選ばれない。
public struct ContrastAnalyzer: Sendable {
    public struct Result: Sendable, Hashable, Codable {
        public var ratio: Double
        public var foreground: RGB
        public var background: RGB
    }

    public struct RGB: Sendable, Hashable, Codable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// WCAG の相対輝度。成分は 0〜1 の sRGB。
        public var relativeLuminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        public var hex: String {
            String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
        }
    }

    public static func ratio(_ first: RGB, _ second: RGB) -> Double {
        let lighter = max(first.relativeLuminance, second.relativeLuminance)
        let darker = min(first.relativeLuminance, second.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    /// 画像を sRGB の RGBA8 に描き直して持つ。
    public init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, rgba: pixels)
    }

    /// テスト用。上の行から順に RGBA8 を並べた配列。
    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        pixels = rgba
    }

    /// `rect` は画素単位（左上原点）。判定できないときは nil。
    public func analyze(rect: CGRect) -> Result? {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let area = rect.insetBy(dx: 1, dy: 1).integral.intersection(bounds)
        guard area.width >= 4, area.height >= 4 else { return nil }
        var counts = [UInt32: Int]()
        let minX = Int(area.minX)
        let maxX = Int(area.maxX)
        let minY = Int(area.minY)
        let maxY = Int(area.maxY)
        // 大きな要素は間引いて数える（最大でおよそ 4 万画素）
        let step = max(1, Int((Double((maxX - minX) * (maxY - minY)) / 40000).squareRoot()))
        var total = 0
        for row in stride(from: minY, to: maxY, by: step) {
            for column in stride(from: minX, to: maxX, by: step) {
                let offset = (row * width + column) * 4
                // 4 ビットに量子化して近い色をまとめる
                let key = (UInt32(pixels[offset] >> 4) << 8) | (UInt32(pixels[offset + 1] >> 4) << 4) | UInt32(pixels[offset + 2] >> 4)
                counts[key, default: 0] += 1
                total += 1
            }
        }
        guard total > 0, let background = counts.max(by: { $0.value < $1.value }) else { return nil }
        let backgroundColor = Self.color(forKey: background.key)
        var distinct = [(color: RGB, ratio: Double, count: Int)]()
        var distinctCount = 0
        for (key, count) in counts where key != background.key {
            let color = Self.color(forKey: key)
            let ratio = Self.ratio(color, backgroundColor)
            guard ratio >= 1.25 else { continue }
            distinct.append((color, ratio, count))
            distinctCount += count
        }
        // 文字らしい画素がほとんど無ければ判定しない
        guard distinctCount >= max(6, total / 500) else { return nil }
        distinct.sort { $0.ratio > $1.ratio }
        let target = max(1, distinctCount / 10)
        var accumulated = 0
        for entry in distinct {
            accumulated += entry.count
            if accumulated >= target {
                return Result(ratio: entry.ratio, foreground: entry.color, background: backgroundColor)
            }
        }
        return nil
    }

    private static func color(forKey key: UInt32) -> RGB {
        /// 量子化の箱の中央の色に戻す
        func channel(_ shift: UInt32) -> Double {
            Double(((key >> shift) & 0xF) * 17) / 255
        }
        return RGB(red: channel(8), green: channel(4), blue: channel(0))
    }
}
