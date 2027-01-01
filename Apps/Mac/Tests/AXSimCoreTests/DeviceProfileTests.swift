import CoreGraphics
import Foundation
import Testing
@testable import AXSimCore

struct DeviceProfileTests {
    private func display(_ type: String, width: Int, height: Int, radii: [Int], rotation: Int = 0) -> [String: Any] {
        [
            "displayType": type, "width": width, "height": height, "scale": 3, "hdpi": 460, "nativeRotation": rotation, "chromeIdentifier": "chrome.\(width)",
            "cornerRadiusUL": radii[0], "cornerRadiusUR": radii[1], "cornerRadiusLL": radii[2], "cornerRadiusLR": radii[3]
        ]
    }

    @Test func readsEachBuiltInDisplayOfAFoldable() throws {
        let plist: [String: Any] = ["capabilities": ["displays": [
            display("integrated", width: 1398, height: 2034, radii: [8, 59, 8, 59]),
            display("integrated", width: 2007, height: 2853, radii: [55, 55, 55, 55], rotation: 270),
            display("tvOut", width: 720, height: 480, radii: [0, 0, 0, 0])
        ]]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let profile = try #require(DeviceProfile.parse(data) { _ in nil })
        #expect(profile.isFoldable)
        #expect(profile.displays.count == 2, "外部ディスプレイは数えない")
        let outer = try #require(profile.display(pixelSize: CGSize(width: 1398, height: 2034)))
        #expect(outer.pointSize == CGSize(width: 466, height: 678))
        #expect(outer.corners == .init(topLeft: 8, topRight: 59, bottomLeft: 8, bottomRight: 59))
        #expect(profile.displays[1].isSideways)
        #expect(profile.displays[1].pointSize == CGSize(width: 951, height: 669))
    }

    @Test func readsTheFrameAndButtons() throws {
        let json = """
        {"identifier":"c","images":{"topLeft":"TL","top":"T","topRight":"TR","right":"R","bottomRight":"BR","bottom":"B","bottomLeft":"BL","left":"L",
        "sizing":{"leftWidth":26,"rightWidth":22,"topHeight":14,"bottomHeight":14}},
        "inputs":[{"name":"power","anchor":"right","image":"P","align":"leading","onTop":false,"usagePage":12,"usage":48,
        "offsets":{"normal":{"x":-15,"y":202},"rollover":{"x":-10,"y":202}}}]}
        """
        let chrome = try #require(DeviceChrome.parse(Data(json.utf8), folder: "/c"))
        #expect(chrome.insets == .init(top: 14, left: 26, bottom: 14, right: 22))
        #expect(chrome.images.topLeft == "/c/TL.pdf")
        let power = try #require(chrome.buttons.first)
        #expect(power.anchor == .right)
        #expect(power.rolloverOffset.x - power.offset.x == 5)
        let body = CGSize(width: 514, height: 706)
        let size = CGSize(width: 16, height: 113)
        #expect(power.frame(imageSize: size, offset: power.offset, body: body) == CGRect(x: 491, y: 202, width: 16, height: 113))
        #expect(power.frame(imageSize: size, offset: power.rolloverOffset, body: body).minX == 496, "外へ 5 ポイント浮く")
    }

    @Test func keepsTheRealSizeRatioBetweenDevices() {
        let phone = DeviceScale.Item(size: CGSize(width: 400, height: 900), pointsPerInch: 150)
        let pad = DeviceScale.Item(size: CGSize(width: 1000, height: 1400), pointsPerInch: 130)
        let bounds = CGSize(width: 500, height: 700)
        let phoneScale = DeviceScale.factor(for: phone, among: [phone, pad], in: bounds)
        let padScale = DeviceScale.factor(for: pad, among: [phone, pad], in: bounds)
        #expect(padScale == 0.5, "いちばん大きい端末が枠いっぱいになる")
        #expect(abs(phoneScale * 150 - padScale * 130) < 0.001, "1 インチの長さがそろう")
    }
}
