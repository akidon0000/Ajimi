import AXSimCore
import Foundation
import Observation

/// 登録した場所と経路。窓をまたいで共有し、UserDefaults に残す。
@MainActor
@Observable
final class LocationLibrary {
    static let shared = LocationLibrary()

    var locations = [SavedLocation]() {
        didSet { save() }
    }

    var routes = [LocationRoute]() {
        didSet { save() }
    }

    private static let key = "locationLibrary"

    private struct Stored: Codable {
        var locations: [SavedLocation]
        var routes: [LocationRoute]
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            locations = stored.locations
            routes = stored.routes
        }
    }

    private func save() {
        let stored = Stored(locations: locations, routes: routes)
        UserDefaults.standard.set(try? JSONEncoder().encode(stored), forKey: Self.key)
    }

    func addLocation(name: String, latitude: Double, longitude: Double) -> SavedLocation {
        let location = SavedLocation(name: name, latitude: latitude, longitude: longitude)
        locations.append(location)
        return location
    }

    func addRoute(name: String) -> LocationRoute {
        let route = LocationRoute(name: name)
        routes.append(route)
        return route
    }
}
