import AppKit
import AXSimCore
import SwiftUI

/// 端末の外枠の絵。DeviceKit の部品を、画面の大きさに合わせて組み立てる。
@MainActor
enum DeviceFrame {
    private static var cache: [String: NSImage] = [:]

    static func image(for display: DeviceProfile.Display) -> NSImage? {
        guard let chrome = display.chrome else { return nil }
        let size = display.bodySize
        let key = "\(chrome.identifier) \(size.width)x\(size.height)"
        if let image = cache[key] { return image }
        let images = chrome.images
        if let path = images.composite, let whole = NSImage(contentsOfFile: path) {
            let image = NSImage(size: size, flipped: false) { _ in
                stretch(whole, to: size)
                return true
            }
            cache[key] = image
            return image
        }
        let parts = [images.topLeft, images.top, images.topRight, images.right, images.bottomRight, images.bottom, images.bottomLeft, images.left]
            .compactMap(NSImage.init(contentsOfFile:))
        guard parts.count == 8 else { return nil }
        let image = NSImage(size: size, flipped: true) { _ in
            draw(parts, in: size)
            return true
        }
        cache[key] = image
        return image
    }

    /// 角はそのまま置き、間だけを伸ばす。同じ枠を使う機種でも、画面の大きさは少しずつ違う。
    private static func stretch(_ image: NSImage, to size: CGSize) {
        let corner: CGFloat = 110
        func spans(_ source: CGFloat, _ target: CGFloat) -> [(from: ClosedRange<CGFloat>, to: ClosedRange<CGFloat>)] {
            if abs(source - target) < 0.5 { return [(0...source, 0...target)] }
            return [
                (0...corner, 0...corner), (corner...(source - corner), corner...(target - corner)),
                ((source - corner)...source, (target - corner)...target)
            ]
        }
        for column in spans(image.size.width, size.width) {
            for row in spans(image.size.height, size.height) {
                image.draw(
                    in: NSRect(x: column.to.lowerBound, y: row.to.lowerBound, width: column.to.upperBound - column.to.lowerBound, height: row.to.upperBound - row.to.lowerBound),
                    from: NSRect(x: column.from.lowerBound, y: row.from.lowerBound, width: column.from.upperBound - column.from.lowerBound, height: row.from.upperBound - row.from.lowerBound),
                    operation: .sourceOver, fraction: 1
                )
            }
        }
    }

    private static func draw(_ parts: [NSImage], in size: CGSize) {
        let (topLeft, top, topRight, right) = (parts[0], parts[1], parts[2], parts[3])
        let (bottomRight, bottom, bottomLeft, left) = (parts[4], parts[5], parts[6], parts[7])
        func put(_ image: NSImage, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            guard width > 0, height > 0 else { return }
            image.draw(in: NSRect(x: x, y: y, width: width, height: height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        // 辺は、角と 1 ポイント重ねて、つなぎ目に隙間を出さない
        put(top, topLeft.size.width - 1, 0, size.width - topLeft.size.width - topRight.size.width + 2, top.size.height)
        put(bottom, bottomLeft.size.width - 1, size.height - bottom.size.height, size.width - bottomLeft.size.width - bottomRight.size.width + 2, bottom.size.height)
        put(left, 0, topLeft.size.height - 1, left.size.width, size.height - topLeft.size.height - bottomLeft.size.height + 2)
        put(right, size.width - right.size.width, topRight.size.height - 1, right.size.width, size.height - topRight.size.height - bottomRight.size.height + 2)
        put(topLeft, 0, 0, topLeft.size.width, topLeft.size.height)
        put(topRight, size.width - topRight.size.width, 0, topRight.size.width, topRight.size.height)
        put(bottomLeft, 0, size.height - bottomLeft.size.height, bottomLeft.size.width, bottomLeft.size.height)
        put(bottomRight, size.width - bottomRight.size.width, size.height - bottomRight.size.height, bottomRight.size.width, bottomRight.size.height)
    }
}

extension DeviceProfile.Corners {
    func shape(scale: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: topLeft * scale, bottomLeadingRadius: bottomLeft * scale,
            bottomTrailingRadius: bottomRight * scale, topTrailingRadius: topRight * scale, style: .continuous
        )
    }
}

extension DeviceProfile {
    /// 並べるときの大きさ。折りたためる端末は、開いても大きさの比が変わらないよう、開いたときの大きさで見積もる。
    var scaleItem: DeviceScale.Item? {
        guard let first = displays.first else { return nil }
        let sizes = displays.map { $0.nativeRotation % 180 == 0 || !isFoldable ? $0.bodySize : CGSize(width: $0.bodySize.height, height: $0.bodySize.width) }
        let size = CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
        return DeviceScale.Item(size: size, pointsPerInch: first.pointsPerInch)
    }
}
