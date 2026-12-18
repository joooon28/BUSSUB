import CoreLocation
import Foundation

struct KakaoWalkingService {
    func duration(from origin: CLLocationCoordinate2D, to stop: CLLocationCoordinate2D) async throws -> Int {
        var url = URLComponents(string: "https://dapi.kakao.com/v2/routing/walk")!
        url.queryItems = [
            .init(name: "start_x", value: String(origin.longitude)),
            .init(name: "start_y", value: String(origin.latitude)),
            .init(name: "end_x", value: String(stop.longitude)),
            .init(name: "end_y", value: String(stop.latitude)),
            .init(name: "route_mode", value: "SHORTEST")
        ]
        var request = URLRequest(url: url.url!)
        request.setValue("KakaoAK \(LocalSecrets.kakaoRestAPIKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw KakaoTransitError.invalidResponse }
        let result = try JSONDecoder().decode(WalkingResponse.self, from: data)
        guard result.status == "OK", let seconds = result.route?.properties.totalTime, seconds >= 0 else {
            throw KakaoTransitError.status(result.status)
        }
        return seconds
    }
}

private struct WalkingResponse: Decodable {
    let status: String
    let route: WalkingRoute?
}

private struct WalkingRoute: Decodable {
    let properties: WalkingProperties
}

private struct WalkingProperties: Decodable {
    let totalTime: Int
}
