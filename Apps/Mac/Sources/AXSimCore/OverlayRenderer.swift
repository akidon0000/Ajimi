import CoreGraphics
import CoreText
import Foundation

/// 画面の画像に、VoiceOver の順番の枠と番号を描く（MCP のスクリーンショット用）。
/// アプリの画面ではこれを使わず、SwiftUI で同じものを重ねて描く。
public enum OverlayRenderer {
    public static func render(image: CGImage, snapshot: AXSnapshot, stops: [AXNode]) -> CGImage? {
        let width = image.width
        let height = image.height
        guard snapshot.screenSize.width > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = CGFloat(width) / snapshot.screenSize.width
        // UIKit と同じ左上原点で描く
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let accent = CGColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1)
        for (index, node) in stops.enumerated() {
            let rect = CGRect(
                x: node.frame.minX * scale, y: node.frame.minY * scale,
                width: node.frame.width * scale, height: node.frame.height * scale
            )
            context.setStrokeColor(accent)
            context.setLineWidth(max(2, scale))
            context.stroke(rect)
            drawBadge(context: context, number: index + 1, at: CGPoint(x: rect.minX, y: rect.minY), scale: scale, color: accent)
        }
        return context.makeImage()
    }

    static func drawBadge(context: CGContext, number: Int, at origin: CGPoint, scale: CGFloat, color: CGColor) {
        let fontSize = 11 * scale
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let padding = 3 * scale
        let height = ascent + descent + padding
        let width = max(textWidth + padding * 2, height)
        // 枠の左上の角に、半分はみ出して置く（中身の文字を隠しにくくする）
        let badge = CGRect(x: max(0, origin.x - width / 2), y: max(0, origin.y - height / 2), width: width, height: height)
        context.setFillColor(color)
        context.addPath(CGPath(roundedRect: badge, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
        context.fillPath()
        context.saveGState()
        // 上下を反転した座標で描いているので、文字だけ向きを戻す。y はベースライン
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: badge.midX - textWidth / 2, y: badge.midY + (ascent - descent) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

/// MCP からアプリへ「この端末のこの要素を見せて」と伝える。
public enum AppLink {
    public static let notificationName = Notification.Name("dev.akidon0000.ajimi.show")

    public static func post(udid: String, elementID: String?) {
        var userInfo = ["udid": udid]
        if let elementID {
            userInfo["elementID"] = elementID
        }
        DistributedNotificationCenter.default().postNotificationName(
            notificationName, object: nil, userInfo: userInfo, deliverImmediately: true
        )
    }
}
