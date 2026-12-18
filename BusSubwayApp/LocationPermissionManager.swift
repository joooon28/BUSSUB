import CoreLocation
import Foundation

@MainActor
final class LocationPermissionManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var status: CLAuthorizationStatus
    private let manager = CLLocationManager()
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var statusText: String {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: "위치 권한 허용됨"
        case .notDetermined: "잠금화면 확인 버튼을 사용하려면 먼저 위치 권한을 허용하세요."
        case .denied, .restricted: "위치 권한이 꺼져 있습니다. iPhone 설정에서 허용해 주세요."
        @unknown default: "위치 권한 상태를 확인할 수 없습니다."
        }
    }

    func requestPermission() {
        guard status == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
    }

    func currentLocation() async throws -> CLLocation {
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            throw LocationError.permissionRequired
        }
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return try await withCheckedThrowingContinuation { continuation in
            locationContinuation = continuation
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let continuation = locationContinuation else { return }
        locationContinuation = nil
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSinceNow) < 120 else {
            continuation.resume(throwing: LocationError.invalidLocation)
            return
        }
        continuation.resume(returning: location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationContinuation?.resume(throwing: error)
        locationContinuation = nil
    }
}

private enum LocationError: LocalizedError {
    case permissionRequired, invalidLocation
    var errorDescription: String? {
        switch self {
        case .permissionRequired: "위치 권한을 먼저 허용해 주세요."
        case .invalidLocation: "최신 위치를 확인하지 못했습니다. 다시 시도해 주세요."
        }
    }
}
