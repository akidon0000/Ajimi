import AXSimCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 要素を JSON にする。
enum NodeJSON {
    static func frame(_ rect: CGRect) -> [Double] {
        [rect.minX, rect.minY, rect.width, rect.height].map { (Double($0) * 10).rounded() / 10 }
    }

    static func compact(_ node: AXNode) -> [String: Any] {
        var item: [String: Any] = ["id": node.id, "frame": frame(node.frame)]
        if let role = node.role {
            item["role"] = role
        }
        if let label = node.label {
            item["label"] = label
        }
        if let value = node.value {
            item["value"] = value
        }
        if let hint = node.hint {
            item["hint"] = hint
        }
        if let identifier = node.identifier {
            item["identifier"] = identifier
        }
        if !node.traits.names.isEmpty {
            item["traits"] = node.traits.names
        }
        if node.isAssistiveTechnologyFocused {
            item["voiceover_focused"] = true
        }
        if !node.isEnabled {
            item["enabled"] = false
        }
        if !node.customContent.isEmpty {
            item["custom_content"] = node.customContent.map { ["label": $0.label, "value": $0.value] }
        }
        return item
    }

    static func issue(_ issue: AuditIssue, snapshot: AXSnapshot) -> [String: Any] {
        var item: [String: Any] = [
            "rule": issue.rule.rawValue, "severity": issue.severity.rawValue,
            "title": issue.title, "detail": issue.detail, "suggestion": issue.suggestion
        ]
        if let elementID = issue.elementID {
            item["element_id"] = elementID
        }
        if let node = issue.elementID.flatMap(snapshot.node(id:)) {
            item["element"] = node.displayName
        }
        if let rect = issue.frame {
            item["frame"] = frame(rect)
        }
        return item
    }

    static func tree(_ node: AXNode) -> [String: Any] {
        var item = compact(node)
        if let className = node.className {
            item["class"] = className
        }
        if let viewController = node.viewController {
            item["view_controller"] = viewController
        }
        if !node.children.isEmpty {
            item["children"] = node.children.map(tree)
        }
        return item
    }
}

enum PNGEncoder {
    static func encode(_ image: CGImage, maxWidth: Int) -> Data? {
        var output = image
        if image.width > maxWidth, maxWidth > 0 {
            let height = Int(Double(image.height) * Double(maxWidth) / Double(image.width))
            if let context = CGContext(
                data: nil, width: maxWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: maxWidth, height: height))
                output = context.makeImage() ?? image
            }
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
