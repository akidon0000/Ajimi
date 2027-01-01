import CoreGraphics
import Foundation

/// 機種ごとの画面の大きさと形。Xcode が入れる端末の定義（simdevicetype）から読む。
public struct DeviceProfile: Equatable, Sendable {
    public struct Display: Equatable, Sendable {
        public var pixelSize: CGSize
        public var scale: CGFloat
        /// 1 インチあたりの画素。
        public var pixelsPerInch: CGFloat
        /// simctl で指定する、画面の番号。
        public var screenID: Int
        /// 角の丸みの半径（ポイント）。描かれる向きのまま。
        public var nativeCorners: Corners
        public var chrome: DeviceChrome?
        /// 横倒しに描かれるか。枠の絵も横倒しのものが入っている。
        public var isSideways: Bool

        public var nativePointSize: CGSize {
            CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
        }

        public var sidewaysScreen: SidewaysScreen? {
            isSideways ? SidewaysScreen(nativeSize: nativePointSize) : nil
        }

        /// 正しい向きの大きさ（ポイント）。
        public var pointSize: CGSize {
            sidewaysScreen?.size ?? nativePointSize
        }

        public var corners: Corners {
            guard isSideways else { return nativeCorners }
            let native = nativeCorners
            return Corners(topLeft: native.bottomLeft, topRight: native.topLeft, bottomLeft: native.bottomRight, bottomRight: native.topRight)
        }

        /// 画面の外側の、枠の太さ。
        public var insets: DeviceChrome.Insets {
            guard let native = chrome?.insets else { return .zero }
            return isSideways ? .init(top: native.left, left: native.bottom, bottom: native.right, right: native.top) : native
        }

        public var pointsPerInch: CGFloat {
            pixelsPerInch / scale
        }

        /// 枠まで含めた大きさ（ポイント）。
        public var bodySize: CGSize {
            CGSize(width: pointSize.width + insets.left + insets.right, height: pointSize.height + insets.top + insets.bottom)
        }
    }

    public struct Corners: Equatable, Sendable {
        public var topLeft: CGFloat
        public var topRight: CGFloat
        public var bottomLeft: CGFloat
        public var bottomRight: CGFloat
    }

    /// 本体の画面。折りたためる端末は、外側、内側の順に 2 つある。
    public var displays: [Display]

    public var isFoldable: Bool {
        displays.count > 1
    }

    /// 画素の大きさが合う画面。
    public func display(pixelSize: CGSize) -> Display? {
        displays.first { $0.pixelSize == pixelSize }
    }

    public static func load(deviceType name: String) -> DeviceProfile? {
        let path = "/Library/Developer/CoreSimulator/Profiles/DeviceTypes/\(name).simdevicetype/Contents/Resources/capabilities.plist"
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return parse(data) { DeviceChrome.load(identifier: $0) }
    }

    static func parse(_ data: Data, chrome: (String) -> DeviceChrome?) -> DeviceProfile? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let capabilities = plist["capabilities"] as? [String: Any],
              let items = capabilities["displays"] as? [[String: Any]] else { return nil }
        var displays = items.compactMap { item -> Display? in
            func number(_ key: String) -> CGFloat? {
                (item[key] as? NSNumber).map { CGFloat($0.doubleValue) }
            }
            guard item["displayType"] as? String == "integrated",
                  let width = number("width"), let height = number("height"), let scale = number("scale"), scale > 0,
                  let density = number("hdpi"), density > 0 else { return nil }
            return Display(
                pixelSize: CGSize(width: width, height: height), scale: scale, pixelsPerInch: density,
                screenID: Int(number("screenID") ?? 1),
                nativeCorners: Corners(
                    topLeft: number("cornerRadiusUL") ?? 0, topRight: number("cornerRadiusUR") ?? 0,
                    bottomLeft: number("cornerRadiusLL") ?? 0, bottomRight: number("cornerRadiusLR") ?? 0
                ),
                chrome: (item["chromeIdentifier"] as? String).flatMap(chrome),
                isSideways: number("nativeRotation") == 270
            )
        }
        // iPad の定義にも 270 があるが、画面は縦のまま描かれる。横倒しになるのは、折りたためる端末の内側だけ
        if displays.count == 1 {
            displays[0].isSideways = false
        }
        return displays.isEmpty ? nil : DeviceProfile(displays: displays)
    }
}

/// 端末の外枠の絵と、側面のボタン。Xcode が入れる DeviceKit の枠（devicechrome）から読む。単位はポイント。
public struct DeviceChrome: Equatable, Sendable {
    public struct Insets: Equatable, Sendable {
        public static let zero = Insets(top: 0, left: 0, bottom: 0, right: 0)
        public var top: CGFloat
        public var left: CGFloat
        public var bottom: CGFloat
        public var right: CGFloat
    }

    public struct Button: Equatable, Sendable, Identifiable {
        public enum Anchor: String, Sendable {
            case left
            case right
            case top
            case bottom
        }

        public var id: String
        public var title: String
        public var imagePath: String
        public var anchor: Anchor
        public enum Align: String, Sendable {
            case leading
            case center
            case trailing
        }

        public var align: Align
        /// 枠の絵より手前に置くか（ホームボタン）。ほかのボタンは枠の後ろから出る。
        public var isOnTop: Bool
        /// 枠の端からの位置。端に垂直な向きはボタンの中心、端に沿う向きは `align` の側のボタンの端。
        public var offset: CGPoint
        /// カーソルを合わせて、浮き上がったときの位置。
        public var rolloverOffset: CGPoint
        public var usagePage: UInt64
        public var usage: UInt64

        /// 枠の左上から見た、ボタンの絵の位置。
        public func frame(imageSize: CGSize, offset: CGPoint, body: CGSize) -> CGRect {
            func along(_ offset: CGFloat, length: CGFloat, total: CGFloat) -> CGFloat {
                switch align {
                case .leading: offset
                case .center: (total - length) / 2 + offset
                case .trailing: total + offset - length
                }
            }
            let origin = switch anchor {
            case .left: CGPoint(x: offset.x - imageSize.width / 2, y: along(offset.y, length: imageSize.height, total: body.height))
            case .right: CGPoint(x: body.width + offset.x - imageSize.width / 2, y: along(offset.y, length: imageSize.height, total: body.height))
            case .top: CGPoint(x: along(offset.x, length: imageSize.width, total: body.width), y: offset.y - imageSize.height / 2)
            case .bottom: CGPoint(x: along(offset.x, length: imageSize.width, total: body.width), y: body.height + offset.y - imageSize.height / 2)
            }
            return CGRect(origin: origin, size: imageSize)
        }
    }

    /// 枠の絵の部品。角はそのまま置き、辺は伸ばす。
    public struct Images: Equatable, Sendable {
        public var topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left: String
        /// 組み立て済みの絵。あれば、部品より優先する（iPhone Duo の部品は、中身が仮の絵になっている）。
        public var composite: String?
    }

    public var identifier: String
    public var images: Images
    /// 画面の外側の、枠の太さ。
    public var insets: Insets
    public var buttons: [Button]

    public static func load(identifier: String) -> DeviceChrome? {
        guard let name = identifier.split(separator: ".").last else { return nil }
        let folder = "/Library/Developer/DeviceKit/Chrome/\(name).devicechrome/Contents/Resources"
        guard let data = FileManager.default.contents(atPath: "\(folder)/chrome.json") else { return nil }
        return parse(data, folder: folder)
    }

    static func parse(_ data: Data, folder: String) -> DeviceChrome? {
        struct File: Decodable {
            struct Images: Decodable {
                struct Sizing: Decodable { var leftWidth, rightWidth, topHeight, bottomHeight: CGFloat }
                var topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left: String
                var composite: String?
                var sizing: Sizing
            }

            struct Input: Decodable {
                struct Point: Decodable { var x, y: CGFloat }
                struct Offsets: Decodable { var normal, rollover: Point }
                var name, anchor, image: String
                var align: String?
                var onTop: Bool?
                var accessibilityTitle: String?
                var offsets: Offsets
                var usagePage, usage: UInt64
            }

            var identifier: String
            var images: Images
            var inputs: [Input]
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let sizing = file.images.sizing
        func path(_ name: String) -> String {
            "\(folder)/\(name).pdf"
        }
        let images = file.images
        return DeviceChrome(
            identifier: file.identifier,
            images: Images(
                topLeft: path(images.topLeft), top: path(images.top), topRight: path(images.topRight), right: path(images.right),
                bottomRight: path(images.bottomRight), bottom: path(images.bottom), bottomLeft: path(images.bottomLeft), left: path(images.left),
                composite: images.composite.map(path)
            ),
            insets: Insets(top: sizing.topHeight, left: sizing.leftWidth, bottom: sizing.bottomHeight, right: sizing.rightWidth),
            buttons: file.inputs.compactMap { input in
                Button.Anchor(rawValue: input.anchor).map {
                    Button(
                        id: input.name, title: input.accessibilityTitle ?? input.name, imagePath: path(input.image), anchor: $0,
                        align: input.align.flatMap(Button.Align.init) ?? .leading, isOnTop: input.onTop ?? false,
                        offset: CGPoint(x: input.offsets.normal.x, y: input.offsets.normal.y),
                        rolloverOffset: CGPoint(x: input.offsets.rollover.x, y: input.offsets.rollover.y),
                        usagePage: input.usagePage, usage: input.usage
                    )
                }
            }
        )
    }
}

/// 並べた端末の大きさ。1 インチあたりの長さをそろえ、実物と同じ大きさの比で見せる。
public enum DeviceScale {
    public struct Item: Equatable, Sendable {
        public var size: CGSize
        public var pointsPerInch: CGFloat

        public init(size: CGSize, pointsPerInch: CGFloat) {
            self.size = size
            self.pointsPerInch = pointsPerInch
        }
    }

    /// `item` を何倍で描くか。どの端末も `bounds` に収まる。
    public static func factor(for item: Item, among items: [Item], in bounds: CGSize) -> CGFloat {
        let perInch = (items + [item]).map { min(bounds.width / $0.size.width, bounds.height / $0.size.height) * $0.pointsPerInch }.min() ?? 0
        return max(0, perInch / item.pointsPerInch)
    }
}
