@testable import AXSimCore
import CoreGraphics
import Testing

struct ContrastAnalyzerTests {
    /// 背景の上に、文字のつもりの横線を何本か描いた画像を作る。
    private func image(background: UInt8, text: UInt8, separator: UInt8? = nil) -> ContrastAnalyzer {
        let width = 100
        let height = 40
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var value = background
                if (10..<30).contains(x), y % 6 == 0 || y % 6 == 1 {
                    value = text
                }
                if let separator, y == height - 3 {
                    value = separator
                }
                let offset = (y * width + x) * 4
                pixels[offset] = value
                pixels[offset + 1] = value
                pixels[offset + 2] = value
                pixels[offset + 3] = 255
            }
        }
        return ContrastAnalyzer(width: width, height: height, rgba: pixels)
    }

    @Test("白地に黒は高いコントラスト")
    func blackOnWhiteIsHigh() throws {
        let result = try #require(image(background: 255, text: 0).analyze(rect: CGRect(x: 0, y: 0, width: 100, height: 40)))
        #expect(result.ratio > 15)
    }

    @Test("白地に薄い灰色は低いコントラスト")
    func lightGrayOnWhiteIsLow() throws {
        let result = try #require(image(background: 255, text: 0xD0).analyze(rect: CGRect(x: 0, y: 0, width: 100, height: 40)))
        #expect(result.ratio < 2)
    }

    @Test("区切り線より文字の色を選ぶ")
    func prefersTextOverSeparator() throws {
        let result = try #require(image(background: 255, text: 0, separator: 0xEE).analyze(rect: CGRect(x: 0, y: 0, width: 100, height: 40)))
        #expect(result.ratio > 15)
    }

    @Test("一色だけなら判定しない")
    func singleColorIsUndetermined() {
        #expect(image(background: 255, text: 255).analyze(rect: CGRect(x: 0, y: 0, width: 100, height: 40)) == nil)
    }

    @Test("WCAGの式")
    func wcagFormula() {
        let black = ContrastAnalyzer.RGB(red: 0, green: 0, blue: 0)
        let white = ContrastAnalyzer.RGB(red: 1, green: 1, blue: 1)
        #expect(abs(ContrastAnalyzer.ratio(black, white) - 21) < 0.01)
        #expect(white.hex == "#FFFFFF")
    }
}
