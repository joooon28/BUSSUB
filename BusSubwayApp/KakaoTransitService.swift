import CoreLocation
import Foundation
import MapKit

struct KakaoTransitRoute: Decodable, Identifiable {
    let properties: Properties
    let steps: [Step]

    var id: String { steps.map { $0.properties.guidance ?? $0.properties.type }.joined(separator: "|") }
    var totalTime: Int { properties.totalTime }
    var transferCount: Int { properties.transfers }
    var totalWalkTime: Int {
        steps.filter { $0.properties.type == "WALKING" }.reduce(0) { $0 + $1.properties.time }
    }
    var subwayJourney: SubwayJourneyContext? {
        for step in steps where step.properties.type == "SUBWAY" {
            let vehicles = step.properties.vehicles?.map(\.name) ?? []
            guard vehicles.contains(where: { $0 == "2" || $0.contains("2호선") }),
                  let stops = step.properties.stops,
                  let first = stops.first?.name,
                  let last = stops.last?.name,
                  let journey = SeoulLine2Stations.journey(from: first, to: last,
                      guidance: ([step.properties.guidance ?? ""] + vehicles).joined(separator: " "),
                      nextStop: stops.dropFirst().first?.name,
                      plannedTravelSeconds: step.properties.time) else { continue }
            return journey
        }
        return nil
    }
    var line5Journey: SubwayJourneyContext? {
        for step in steps where step.properties.type == "SUBWAY" {
            let vehicles = step.properties.vehicles?.map(\.name) ?? []
            guard vehicles.contains(where: { $0 == "5" || $0.contains("5호선") }),
                  let stops = step.properties.stops,
                  let first = stops.first?.name,
                  let last = stops.last?.name else { continue }
            return SeoulLine5Stations.journey(from: first, to: last,
                apiStops: stops.map(\.name), plannedTravelSeconds: step.properties.time)
        }
        return nil
    }
    var firstBus: (routes: [String], stop: String, walkSeconds: Int, stopCoordinate: CLLocationCoordinate2D?)? {
        var walkSeconds = 0
        for step in steps {
            if step.properties.type == "SUBWAY" { return nil }
            if step.properties.type == "BUS",
               let routes = step.properties.vehicles?.map(\.name), !routes.isEmpty,
               let stop = step.properties.stops?.first?.name {
                let point = step.path?.points.first
                let coordinate: CLLocationCoordinate2D?
                if let point, point.count >= 2,
                   (-180...180).contains(point[0]), (-90...90).contains(point[1]) {
                    coordinate = CLLocationCoordinate2D(latitude: point[1], longitude: point[0])
                } else {
                    coordinate = nil
                }
                return (routes, stop, walkSeconds, coordinate)
            }
            walkSeconds += step.properties.time
        }
        return nil
    }
    var busJourney: BusJourneyContext? {
        guard firstBus != nil else { return nil }
        guard let step = steps.first(where: { $0.properties.type == "BUS" }),
              let raw = step.path?.points, raw.count >= 2,
              let boarding = step.properties.stops?.first?.name,
              let alighting = step.properties.stops?.last?.name else { return nil }
        let points = raw.compactMap { pair -> BusJourneyPoint? in
            guard pair.count >= 2, (-180...180).contains(pair[0]),
                  (-90...90).contains(pair[1]) else { return nil }
            return .init(latitude: pair[1], longitude: pair[0])
        }
        guard points.count >= 2 else { return nil }
        let stride = max(1, Int(ceil(Double(points.count - 1) / 23)))
        var sampled = Swift.stride(from: 0, to: points.count - 1, by: stride).map { points[$0] }
        sampled.append(points[points.count - 1])
        return BusJourneyContext(boardingStop: boarding, alightingStop: alighting,
                                 plannedTravelSeconds: step.properties.time, points: sampled)
    }
    var routeDisplay: JourneyRouteDisplay? {
        let segments = steps.compactMap { step -> JourneyRouteSegment? in
            let properties = step.properties
            // Some Kakao steps omit distance. Keep the step so the transport order
            // and its icon cannot disappear from the lock-screen route track.
            let pathDistance = zip(step.path?.points ?? [], (step.path?.points ?? []).dropFirst())
                .reduce(0.0) { total, pair in
                    guard pair.0.count >= 2, pair.1.count >= 2 else { return total }
                    let from = CLLocation(latitude: pair.0[1], longitude: pair.0[0])
                    let to = CLLocation(latitude: pair.1[1], longitude: pair.1[0])
                    return total + from.distance(from: to)
                }
            let fallbackDistance = max(1, properties.time / 60) *
                (properties.type == "WALKING" ? 75 : 500)
            let distance = max(1, properties.distance ??
                (pathDistance >= 1 ? Int(pathDistance.rounded()) : fallbackDistance))
            let vehicle = properties.vehicles?.first
            let mode: JourneyRouteMode
            let label: String
            switch properties.type {
            case "WALKING":
                mode = .walking; label = "도보"
            case "BUS":
                mode = vehicle?.type == "광역" || vehicle?.type == "직행" ? .metropolitanBus : .localBus
                label = vehicle?.name ?? "버스"
            case "SUBWAY":
                let names = properties.vehicles?.map(\.name) ?? []
                if names.contains(where: { $0 == "2" || $0.contains("2호선") }) {
                    mode = .subway2; label = "2호선"
                } else if names.contains(where: { $0 == "5" || $0.contains("5호선") }) {
                    mode = .subway5; label = "5호선"
                } else {
                    mode = .otherSubway
                    let name = vehicle?.name ?? "지하철"
                    label = name.allSatisfy(\.isNumber) ? "\(name)호선" : name
                }
            default: return nil
            }
            var segment = JourneyRouteSegment(mode: mode, label: label, distanceMeters: distance,
                                              boardingStop: properties.stops?.first?.name,
                                              alightingStop: properties.stops?.last?.name)
            segment.plannedTravelSeconds = properties.time
            if properties.type == "BUS" {
                segment.busRoutes = properties.vehicles?.map(\.name)
                let points = (step.path?.points ?? []).compactMap { pair -> BusJourneyPoint? in
                    guard pair.count >= 2, (-180...180).contains(pair[0]),
                          (-90...90).contains(pair[1]) else { return nil }
                    return .init(latitude: pair[1], longitude: pair[0])
                }
                if points.count >= 2 {
                    let stride = max(1, Int(ceil(Double(points.count - 1) / 23)))
                    var sampled = Swift.stride(from: 0, to: points.count - 1, by: stride).map { points[$0] }
                    sampled.append(points[points.count - 1])
                    segment.busPoints = sampled
                }
            }
            return segment
        }
        return segments.isEmpty ? nil : JourneyRouteDisplay(segments: segments)
    }
    var routeKind: JourneyRouteKind? {
        let segments = routeDisplay?.segments ?? []
        if segments.contains(where: { $0.mode == .subway5 }),
           segments.contains(where: { $0.mode == .subway2 }),
           segments.contains(where: {
               $0.mode == .localBus && ["50", "1-4", "10"].contains($0.label)
           }) {
            return .misaLine5
        }
        if !segments.contains(where: { $0.mode == .subway5 }),
           segments.contains(where: { $0.mode == .metropolitanBus }),
           segments.contains(where: { $0.mode == .subway2 }) {
            return .metropolitanLine2
        }
        return nil
    }
    var firstTransport: String {
        steps.first(where: { $0.properties.type == "BUS" || $0.properties.type == "SUBWAY" })?
            .properties.vehicles?.first?.name ?? "대중교통"
    }

    struct Properties: Decodable {
        let totalTime: Int
        let transfers: Int
    }

    struct Step: Decodable {
        let properties: StepProperties
        let path: Path?
    }

    struct Path: Decodable { let points: [[Double]] }

    struct StepProperties: Decodable {
        let type: String
        let distance: Int?
        let time: Int
        let guidance: String?
        let stops: [Stop]?
        let vehicles: [Vehicle]?

        var label: String {
            if type == "WALKING" { return guidance ?? "도보 이동" }
            let vehicleNames = vehicles?.map(\.name).joined(separator: ", ") ?? type
            let firstStop = stops?.first?.name ?? "승차 위치 확인"
            let lastStop = stops?.last?.name ?? "하차 위치 확인"
            return "\(vehicleNames) · \(firstStop) → \(lastStop)"
        }
    }

    struct Stop: Decodable { let name: String }
    struct Vehicle: Decodable { let name: String; let type: String? }
}

private struct KakaoTransitResponse: Decodable {
    let status: String
    let routes: [KakaoTransitRoute]?
}

struct KakaoTransitService {
    func routes(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async throws -> [KakaoTransitRoute] {
        guard !LocalSecrets.kakaoRestAPIKey.isEmpty else { throw KakaoTransitError.missingKey }
        var url = URLComponents(string: "https://dapi.kakao.com/v2/routing/publictraffic")!
        url.queryItems = [
            .init(name: "start_x", value: String(origin.longitude)),
            .init(name: "start_y", value: String(origin.latitude)),
            .init(name: "end_x", value: String(destination.longitude)),
            .init(name: "end_y", value: String(destination.latitude)),
            .init(name: "input_coord", value: "WGS84"),
            .init(name: "output_coord", value: "WGS84")
        ]
        var request = URLRequest(url: url.url!)
        request.setValue("KakaoAK \(LocalSecrets.kakaoRestAPIKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw KakaoTransitError.invalidResponse }
        guard response.statusCode == 200 else { throw KakaoTransitError.http(response.statusCode) }
        let result = try JSONDecoder().decode(KakaoTransitResponse.self, from: data)
        guard result.status == "OK" else { throw KakaoTransitError.status(result.status) }
        return result.routes ?? []
    }
}

enum KakaoTransitError: LocalizedError {
    case missingKey, invalidResponse, http(Int), status(String)

    var errorDescription: String? {
        switch self {
        case .missingKey: "카카오 REST API 키를 로컬 .env에 입력해 주세요."
        case .invalidResponse: "카카오 경로 응답을 확인할 수 없습니다."
        case .http(let code): "카카오 경로 요청 실패 (HTTP \(code))"
        case .status(let status): "카카오 경로 검색 결과: \(status)"
        }
    }
}

struct SubwayArrivalOption: Codable, Hashable {
    let destination: String
    let secondsUntilArrival: Int
    let receivedAt: Date
}

struct SeoulSubwayArrivalService {
    enum LookupError: Error { case missingKey, invalidResponse }

    func arrivals(for journey: SubwayJourneyContext) async throws -> [SubwayArrivalOption] {
        let key = LocalSecrets.seoulSubwayAPIKey
        guard !key.isEmpty else { throw LookupError.missingKey }
        let station = journey.boardingStation.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ??
            journey.boardingStation
        guard let url = URL(string: "http://swopenapi.seoul.go.kr/api/subway/\(key)/json/realtimeStationArrival/0/100/\(station)") else {
            throw LookupError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LookupError.invalidResponse }
        let result = try JSONDecoder().decode(Response.self, from: data)
        if result.errorMessage?.code == "INFO-200" { return [] }
        guard result.errorMessage?.code == "INFO-000" else { throw LookupError.invalidResponse }
        let now = Date.now
        let arrivals: [SubwayArrivalOption] = (result.realtimeArrivalList ?? []).compactMap { item in
            guard item.subwayId == (journey.lineName == "2호선" ? "1002" : "1005"),
                  matches(item, journey: journey),
                  let reportedSeconds = Int(item.barvlDt ?? ""), reportedSeconds >= 0,
                  let received = Self.timestamp(item.recptnDt),
                  abs(now.timeIntervalSince(received)) <= 180 else { return nil }
            let adjusted = max(0, reportedSeconds - Int(now.timeIntervalSince(received)))
            return SubwayArrivalOption(destination: item.bstatnNm ?? "열차",
                                       secondsUntilArrival: adjusted, receivedAt: received)
        }.sorted { $0.secondsUntilArrival < $1.secondsUntilArrival }
        #if DEBUG
        print("BUSSUB subway arrivals: station=\(journey.boardingStation) line=\(journey.lineName) direction=\(journey.direction) raw=\(result.realtimeArrivalList?.count ?? 0) matched=\(arrivals.count)")
        #endif
        return arrivals
    }

    private func matches(_ item: Arrival, journey: SubwayJourneyContext) -> Bool {
        if journey.lineName == "2호선" {
            guard item.updnLine?.contains(journey.direction) == true else { return false }
            guard let terminal = item.bstatnNm else { return false }
            return SeoulLine2Stations.journey(from: journey.boardingStation, to: terminal,
                guidance: journey.direction, plannedTravelSeconds: 0)?
                .stations.contains(journey.alightingStation) == true
        }
        guard let terminal = item.bstatnNm else { return false }
        let stations = SeoulLine5Stations.towardCity
        guard let start = stations.firstIndex(of: journey.boardingStation),
              let destination = stations.firstIndex(of: journey.alightingStation),
              let end = stations.firstIndex(of: SeoulLine2Stations.normalized(terminal)) else { return false }
        return destination >= start ? end >= destination : end <= destination
    }

    private static func timestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "ko_KR")
        parser.timeZone = TimeZone(identifier: "Asia/Seoul")
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return parser.date(from: value)
    }

    private struct Response: Decodable {
        let errorMessage: Message?
        let realtimeArrivalList: [Arrival]?
    }
    private struct Message: Decodable { let code: String }
    private struct Arrival: Decodable {
        let subwayId: String
        let updnLine: String?
        let bstatnNm: String?
        let barvlDt: String?
        let recptnDt: String?
    }
}

/// Road traffic is a reference signal for a matching bus corridor, not a bus ETA.
struct RoadTrafficSignal {
    let message: String
    let checkedAt: Date
    let isCongested: Bool
}

struct RoadTrafficService {
    func congestion(on route: KakaoTransitRoute) async -> RoadTrafficSignal? {
        guard let bus = route.steps.first(where: { $0.properties.type == "BUS" }),
              let points = bus.path?.points, points.count >= 3,
              let firstPoint = points.first, let lastPoint = points.last,
              let first = coordinate(firstPoint),
              let last = coordinate(lastPoint) else { return nil }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: first))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: last))
        request.transportType = .automobile
        let directions = MKDirections(request: request)
        guard let response = try? await directions.calculate(),
              let drivingRoute = response.routes.first(where: { matches($0, busPoints: points) }),
              drivingRoute.expectedTravelTime > 0,
              let eta = try? await MKDirections(request: request).calculateETA() else { return nil }

        let extraSeconds = eta.expectedTravelTime - drivingRoute.expectedTravelTime
        let isCongested = extraSeconds >= max(300, drivingRoute.expectedTravelTime * 0.25)
        return RoadTrafficSignal(
            message: isCongested ? "도로 정체 지연 예상" : "도로 정체 징후 없음",
            checkedAt: .now,
            isCongested: isCongested
        )
    }

    private func coordinate(_ point: [Double]) -> CLLocationCoordinate2D? {
        guard point.count >= 2, (-180...180).contains(point[0]),
              (-90...90).contains(point[1]) else { return nil }
        return CLLocationCoordinate2D(latitude: point[1], longitude: point[0])
    }

    private func matches(_ drivingRoute: MKRoute, busPoints: [[Double]]) -> Bool {
        let polyline = drivingRoute.polyline
        guard polyline.pointCount >= 2 else { return false }
        var carPoints = [CLLocationCoordinate2D](repeating: .init(), count: polyline.pointCount)
        polyline.getCoordinates(&carPoints, range: NSRange(location: 0, length: polyline.pointCount))
        let strideSize = max(1, busPoints.count / 8)
        let samples = stride(from: 0, to: busPoints.count, by: strideSize)
            .compactMap { coordinate(busPoints[$0]) }
        guard samples.count >= 3 else { return false }
        let nearbyCount = samples.filter { busPoint in
            let point = MKMapPoint(busPoint)
            return carPoints.contains { carPoint in
                point.distance(to: MKMapPoint(carPoint)) <= 400
            }
        }.count
        return Double(nearbyCount) / Double(samples.count) >= 0.75
    }
}
