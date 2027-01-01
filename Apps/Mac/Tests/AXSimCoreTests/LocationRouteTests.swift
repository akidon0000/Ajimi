@testable import AXSimCore
import Foundation
import Testing

struct LocationRouteTests {
    @Test("「緯度, 経度」の文字を読める")
    func parsesCommaSeparated() throws {
        let parsed = try #require(CoordinateParser.parse("35.6812, 139.7671"))
        #expect(parsed.latitude == 35.6812)
        #expect(parsed.longitude == 139.7671)
    }

    @Test("空白だけで区切った文字も読める")
    func parsesSpaceSeparated() throws {
        let parsed = try #require(CoordinateParser.parse("34.6937 135.5023"))
        #expect(parsed.latitude == 34.6937)
        #expect(parsed.longitude == 135.5023)
    }

    @Test("範囲外や数でない文字は読まない")
    func rejectsInvalid() {
        #expect(CoordinateParser.parse("91, 0") == nil)
        #expect(CoordinateParser.parse("0, 181") == nil)
        #expect(CoordinateParser.parse("abc") == nil)
        #expect(CoordinateParser.parse("1, 2, 3") == nil)
    }

    @Test("2 地点のあいだの道のり（東京駅から渋谷駅はおよそ 6.5 km）")
    func distanceBetweenPoints() {
        let tokyo = RoutePoint(latitude: 35.6812, longitude: 139.7671)
        let shibuya = RoutePoint(latitude: 35.6580, longitude: 139.7016)
        let meters = GeoMath.distance(from: tokyo, to: shibuya)
        #expect(meters > 6_000 && meters < 7_000)
    }

    @Test("simctl の再生の所要時間は、道のりを速さで割る")
    func simctlDuration() {
        let route = LocationRoute(
            name: "r",
            points: [RoutePoint(latitude: 0, longitude: 0), RoutePoint(latitude: 0, longitude: 0.01)],
            playback: .simctl, speed: 10
        )
        #expect(abs(route.estimatedDuration - route.totalDistance / 10) < 0.001)
        #expect(route.totalDistance > 1_000)
    }

    @Test("地点ごとの秒数の再生の所要時間は、2 地点目以降の待ちの合計")
    func timedDuration() {
        let route = LocationRoute(
            name: "r",
            points: [
                RoutePoint(latitude: 0, longitude: 0, delay: 99),
                RoutePoint(latitude: 0, longitude: 1, delay: 3),
                RoutePoint(latitude: 0, longitude: 2, delay: 4)
            ],
            playback: .timed
        )
        #expect(route.estimatedDuration == 7)
    }

    @Test("速さの目安は、歩くより走るほうが速い")
    func speedPresetsAreOrdered() {
        let speeds = RouteSpeedPreset.allCases.map(\.metersPerSecond)
        #expect(speeds == speeds.sorted())
    }

    @Test("経路は JSON に書いて読み戻せる")
    func routeRoundTrips() throws {
        let route = LocationRoute(
            name: "歩く", points: [RoutePoint(latitude: 1, longitude: 2, delay: 3)], playback: .timed, speed: 2, updateInterval: 0.5, repeats: true
        )
        let data = try JSONEncoder().encode(route)
        let decoded = try JSONDecoder().decode(LocationRoute.self, from: data)
        #expect(decoded == route)
    }
}
