import CoreLocation
import Foundation

@MainActor
final class CurrentLocationProbe: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var timeoutTask: Task<Void, Never>?

    func fetch() async throws -> CLLocation {
        guard CLLocationManager.locationServicesEnabled() else {
            throw ProbeError.locationDisabled
        }
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else {
            throw ProbeError.permissionRequired
        }

        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.delegate = self
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            manager.startUpdatingLocation()
            timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                self.finish(.failure(ProbeError.timedOut))
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.filter({
            $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 150 &&
                abs($0.timestamp.timeIntervalSinceNow) <= 30
        }).min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy }) else { return }
        finish(.success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        manager.stopUpdatingLocation()
        manager.delegate = nil
        continuation.resume(with: result)
    }
}

private enum ProbeError: Error {
    case locationDisabled
    case permissionRequired
    case staleOrInaccurate
    case timedOut
}
