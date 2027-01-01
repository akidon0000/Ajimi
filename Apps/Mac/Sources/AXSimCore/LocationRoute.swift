import Foundation

/// 登録した場所。
public struct SavedLocation: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var latitude: Double
    public var longitude: Double

    public init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// 経路の 1 地点。
public struct RoutePoint: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var latitude: Double
    public var longitude: Double
    /// 「地点ごとの秒数」で再生するとき、前の地点にとどまってから、この地点へ移るまでの秒数（先頭の地点では使わない）。
    public var delay: Double

    public init(id: UUID = UUID(), latitude: Double, longitude: Double, delay: Double = 5) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.delay = delay
    }
}

/// 登録した経路。地点の並びと、再生のしかた。
public struct LocationRoute: Codable, Identifiable, Hashable, Sendable {
    public enum Playback: String, Codable, CaseIterable, Sendable {
        /// `simctl location start` に任せる。速さと、位置の更新の間隔で決める。
        case simctl
        /// Ajimi が、地点ごとの秒数で、1 地点ずつ位置を移す。
        case timed
    }

    public var id = UUID()
    public var name: String
    public var points: [RoutePoint]
    public var playback: Playback
    /// 速さ（メートル毎秒）。`simctl` の再生で使う。
    public var speed: Double
    /// 位置を更新する間隔（秒）。`simctl` の再生で使う。
    public var updateInterval: Double
    /// 終わったら、最初から繰り返すか。
    public var repeats: Bool

    public init(
        id: UUID = UUID(), name: String, points: [RoutePoint] = [], playback: Playback = .simctl,
        speed: Double = 1.4, updateInterval: Double = 1, repeats: Bool = false
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.playback = playback
        self.speed = speed
        self.updateInterval = updateInterval
        self.repeats = repeats
    }

    /// 地点のあいだの道のり（メートル）。
    public var totalDistance: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + GeoMath.distance(from: $1.0, to: $1.1) }
    }

    /// 1 回通すのにかかる秒数の見込み。
    public var estimatedDuration: Double {
        switch playback {
        case .simctl: speed > 0 ? totalDistance / speed : 0
        case .timed: points.dropFirst().reduce(0) { $0 + $1.delay }
        }
    }
}

/// 速さの目安。
public enum RouteSpeedPreset: String, CaseIterable, Identifiable, Sendable {
    case walk
    case run
    case bicycle
    case car

    public var id: String { rawValue }

    /// メートル毎秒。
    public var metersPerSecond: Double {
        switch self {
        case .walk: 1.4
        case .run: 3
        case .bicycle: 5.5
        case .car: 14
        }
    }
}

public enum GeoMath {
    /// 2 点のあいだの道のり（メートル）。
    public static func distance(from first: RoutePoint, to second: RoutePoint) -> Double {
        let radius = 6_371_000.0
        let lat1 = first.latitude * .pi / 180
        let lat2 = second.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (second.longitude - first.longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}

public enum CoordinateParser {
    /// 「35.6812, 139.7671」「35.6812 139.7671」などを、緯度と経度にする。Apple マップなどからコピーした文字を想定する。
    public static func parse(_ text: String) -> (latitude: Double, longitude: Double)? {
        let separators = CharacterSet(charactersIn: ", \t\n、，")
        let numbers = text.components(separatedBy: separators).compactMap { Double($0) }
        guard numbers.count == 2, (-90...90).contains(numbers[0]), (-180...180).contains(numbers[1]) else { return nil }
        return (numbers[0], numbers[1])
    }
}
