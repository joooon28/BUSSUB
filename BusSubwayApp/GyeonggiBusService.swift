import CoreLocation
import Foundation

struct GyeonggiBusArrival: Codable, Hashable {
    let route: String
    let stop: String
    let firstMinutes: Int?
    let secondMinutes: Int?
    let firstSeats: Int?
    let secondSeats: Int?
}

enum BusArrivalError: LocalizedError {
    case invalidResponse
    case service(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "도착정보 형식을 읽지 못했습니다."
        case .service(let detail): "버스 API 오류: \(detail)"
        }
    }
}

struct GyeonggiBusService {
    private struct RouteStop {
        let route: String
        let routeId: String
        let stationId: String
        let order: Int
        let stop: String
    }

    private let stops: [RouteStop] = [
        .init(route: "9302", routeId: "227000016", stationId: "123000611", order: 24, stop: "잠실광역환승센터"),
        .init(route: "9302-1", routeId: "227000053", stationId: "123000611", order: 26, stop: "잠실광역환승센터"),
        .init(route: "9303", routeId: "227000019", stationId: "123000511", order: 52, stop: "잠실역"),
        .init(route: "9303-1", routeId: "227000039", stationId: "123000511", order: 29, stop: "잠실역")
    ]

    private let misaStops: [RouteStop] = [
        .init(route: "9301", routeId: "234000309", stationId: "227000291", order: 32, stop: "미사강변스타힐스.금빛마을"),
        .init(route: "9303", routeId: "227000019", stationId: "227000291", order: 20, stop: "미사강변스타힐스.금빛마을"),
        .init(route: "9303-1", routeId: "227000039", stationId: "227000291", order: 20, stop: "미사강변스타힐스.금빛마을"),
        .init(route: "9301", routeId: "234000309", stationId: "227000282", order: 33, stop: "미사강변2차푸르지오.센트리버"),
        .init(route: "9302", routeId: "227000016", stationId: "227000282", order: 18, stop: "미사강변2차푸르지오.센트리버"),
        .init(route: "9303", routeId: "227000019", stationId: "227000282", order: 21, stop: "미사강변2차푸르지오.센트리버"),
        .init(route: "9303-1", routeId: "227000039", stationId: "227000282", order: 21, stop: "미사강변2차푸르지오.센트리버"),
        .init(route: "9304", routeId: "227000040", stationId: "227000282", order: 19, stop: "미사강변2차푸르지오.센트리버"),
        .init(route: "9302", routeId: "227000016", stationId: "227000372", order: 19, stop: "미사강변2차푸르지오북측.미사한강공원"),
        .init(route: "9302-1", routeId: "227000053", stationId: "227000372", order: 21, stop: "미사강변2차푸르지오북측.미사한강공원"),
        .init(route: "1-4", routeId: "222000032", stationId: "227000284", order: 104, stop: "미사강변리버스위트칸타빌.리슈빌"),
        .init(route: "10", routeId: "241408004", stationId: "227000284", order: 41, stop: "미사강변리버스위트칸타빌.리슈빌"),
        .init(route: "50", routeId: "241412003", stationId: "227000284", order: 34, stop: "미사강변리버스위트칸타빌.리슈빌"),
        .init(route: "10", routeId: "241408004", stationId: "227000285", order: 42, stop: "센트리버.스타힐스.더샵리버포레"),
        .init(route: "1-4", routeId: "222000032", stationId: "227000285", order: 105, stop: "센트리버.스타힐스.더샵리버포레")
    ]

    func arrival(route: String, stopName: String) async throws -> GyeonggiBusArrival? {
        try await arrival(route: route, stopName: stopName, from: misaStops + stops)
    }

    private func arrival(route: String, stopName: String,
                         from candidates: [RouteStop]) async throws -> GyeonggiBusArrival? {
        let compactName = normalizedStop(stopName)
        guard !compactName.isEmpty else { return nil }
        guard let stop = candidates.first(where: {
            $0.route == route &&
            (compactName.contains(normalizedStop($0.stop)) ||
             normalizedStop($0.stop).contains(compactName))
        }) else { return nil }
        return try await fetch(stop)
    }

    private func normalizedStop(_ name: String) -> String {
        name.filter { $0.isLetter || $0.isNumber }
            .replacingOccurrences(of: "역", with: "")
            .replacingOccurrences(of: "정류장", with: "")
    }

    private func fetch(_ stop: RouteStop) async throws -> GyeonggiBusArrival {
        var parts = URLComponents(string: "https://apis.data.go.kr/6410000/busarrivalservice/v2/getBusArrivalItemv2")!
        parts.queryItems = [
            .init(name: "format", value: "json"),
            .init(name: "stationId", value: stop.stationId),
            .init(name: "routeId", value: stop.routeId),
            .init(name: "staOrder", value: String(stop.order)),
            .init(name: "serviceKey", value: LocalSecrets.gyeonggiBusArrivalKey)
        ]
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw BusArrivalError.invalidResponse }
        let decoded = try JSONDecoder().decode(APIEnvelope.self, from: data)
        guard decoded.response.msgHeader.resultCode.intValue == 0 else {
            throw BusArrivalError.service(decoded.response.msgHeader.resultMessage ?? "알 수 없는 오류")
        }
        guard let item = decoded.response.msgBody?.busArrivalItem?.first else {
            return .init(route: stop.route, stop: stop.stop, firstMinutes: nil, secondMinutes: nil, firstSeats: nil, secondSeats: nil)
        }
        return .init(route: stop.route, stop: stop.stop,
                     firstMinutes: item.predictTime1?.intValue,
                     secondMinutes: item.predictTime2?.intValue,
                     firstSeats: item.remainSeatCnt1?.intValue,
                     secondSeats: item.remainSeatCnt2?.intValue)
    }
}

private struct APIEnvelope: Decodable { let response: APIResponse }
private struct APIResponse: Decodable { let msgHeader: APIHeader; let msgBody: APIBody? }
private struct APIHeader: Decodable { let resultCode: FlexibleValue; let resultMessage: String? }

private struct APIBody: Decodable {
    let busArrivalItem: [APIArrival]?
    enum CodingKeys: String, CodingKey { case busArrivalItem }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let array = try? container.decode([APIArrival].self, forKey: .busArrivalItem) { busArrivalItem = array }
        else if let one = try? container.decode(APIArrival.self, forKey: .busArrivalItem) { busArrivalItem = [one] }
        else { busArrivalItem = nil }
    }
}

private struct APIArrival: Decodable {
    let predictTime1: FlexibleValue?
    let predictTime2: FlexibleValue?
    let remainSeatCnt1: FlexibleValue?
    let remainSeatCnt2: FlexibleValue?
}

private struct FlexibleValue: Decodable {
    let intValue: Int?
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let number = try? value.decode(Int.self) { intValue = number }
        else if let text = try? value.decode(String.self) { intValue = Int(text.trimmingCharacters(in: .whitespaces)) }
        else { intValue = nil }
    }
}

struct BusArrivalService {
    func arrival(route: String, stopName: String,
                 stopCoordinate: CLLocationCoordinate2D? = nil) async throws -> GyeonggiBusArrival? {
        if let gyeonggi = try await GyeonggiBusService().arrival(route: route, stopName: stopName) {
            return gyeonggi
        }
        guard !LocalSecrets.seoulBusArrivalKey.isEmpty else { return nil }
        return try await SeoulBusArrivalService().arrival(route: route, stopName: stopName,
                                                          stopCoordinate: stopCoordinate)
    }
}

private struct SeoulBusArrivalService {
    func arrival(route: String, stopName: String,
                 stopCoordinate: CLLocationCoordinate2D?) async throws -> GyeonggiBusArrival? {
        let search = try await request(path: "stationinfo/getStationByName",
                                       parameters: ["stSrch": stopName])
        let normalized = normalize(stopName)
        let stations = search.items.filter { item in
            guard let name = item["stNm"] else { return false }
            let candidate = normalize(name)
            return candidate.contains(normalized) || normalized.contains(candidate)
        }.sorted { lhs, rhs in
            guard let stopCoordinate else { return false }
            return distance(lhs, to: stopCoordinate) < distance(rhs, to: stopCoordinate)
        }
        for station in stations.prefix(3) {
            guard let arsID = station["arsId"], !arsID.isEmpty else { continue }
            let response = try await request(path: "stationinfo/getStationByUidItem",
                                             parameters: ["arsId": arsID])
            guard let bus = response.items.first(where: {
                normalize($0["rtNm"] ?? $0["busRouteAbrv"] ?? "") == normalize(route)
            }) else { continue }
            return GyeonggiBusArrival(route: route, stop: station["stNm"] ?? stopName,
                firstMinutes: minutes(bus, number: 1), secondMinutes: minutes(bus, number: 2),
                firstSeats: nil, secondSeats: nil)
        }
        return nil
    }

    private func minutes(_ item: [String: String], number: Int) -> Int? {
        if let seconds = Int(item["exps\(number)"] ?? ""), seconds >= 0 {
            return Int(ceil(Double(seconds) / 60))
        }
        if let minutes = Int(item["traTime\(number)"] ?? ""), minutes >= 0 {
            return minutes
        }
        return nil
    }

    private func request(path: String, parameters: [String: String]) async throws -> SeoulBusXML {
        var parts = URLComponents(string: "http://ws.bus.go.kr/api/rest/\(path)")!
        parts.queryItems = (["serviceKey": LocalSecrets.seoulBusArrivalKey] .merging(parameters) { _, new in new })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw BusArrivalError.invalidResponse
        }
        let parsed = SeoulBusXML(data: data)
        guard parsed.headerCode == "0" || parsed.headerCode == "00" else {
            throw BusArrivalError.service(parsed.headerMessage ?? "서울 버스 응답 오류")
        }
        return parsed
    }

    private func normalize(_ value: String) -> String {
        value.filter { $0.isLetter || $0.isNumber }
    }

    private func distance(_ item: [String: String], to coordinate: CLLocationCoordinate2D) -> CLLocationDistance {
        guard let latitude = Double(item["gpsY"] ?? ""),
              let longitude = Double(item["gpsX"] ?? "") else { return .greatestFiniteMagnitude }
        return CLLocation(latitude: latitude, longitude: longitude).distance(from:
            CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }
}

private final class SeoulBusXML: NSObject, XMLParserDelegate {
    private(set) var items: [[String: String]] = []
    private(set) var headerCode: String?
    private(set) var headerMessage: String?
    private var currentItem: [String: String]?
    private var element = ""
    private var value = ""

    init(data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        _ = parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        element = elementName
        value = ""
        if elementName == "itemList" { currentItem = [:] }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "itemList", let currentItem {
            items.append(currentItem)
            self.currentItem = nil
        } else if currentItem != nil {
            currentItem?[elementName] = text
        } else if elementName == "headerCd" {
            headerCode = text
        } else if elementName == "headerMsg" {
            headerMessage = text
        }
        element = ""
        value = ""
    }
}
