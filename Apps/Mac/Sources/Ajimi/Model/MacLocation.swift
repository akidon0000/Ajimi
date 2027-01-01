import CoreLocation

/// この Mac の現在地を 1 回だけ読む。Wi-Fi などから割り出されるので、Wi-Fi の無い Mac では取れないことがある。
@MainActor
final class MacLocation: NSObject, CLLocationManagerDelegate {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D, Error>?

    func current() async throws -> CLLocationCoordinate2D {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation?.resume(throwing: CancellationError())
            self.continuation = continuation
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(.failure(Failure(errorDescription: String(localized: "Location access for Ajimi is off. Allow it in System Settings > Privacy & Security > Location Services."))))
            default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch status {
            case .notDetermined: break
            case .denied, .restricted:
                self.finish(.failure(Failure(errorDescription: String(localized: "Location access for Ajimi is off. Allow it in System Settings > Privacy & Security > Location Services."))))
            default: self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        Task { @MainActor in self.finish(.success(coordinate)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.finish(.failure(Failure(errorDescription: message))) }
    }
}
