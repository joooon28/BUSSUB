import EventKit
import MapKit

struct CalendarEventOption: Identifiable {
    let id: String
    let title: String
    let startDate: Date
    let location: String

    var titleDetails: CalendarTitleDetails { CalendarTitleDetails.parse(title, on: startDate) }
    var placeQueries: [String] {
        var queries: [String] = []
        if !location.isEmpty { queries.append(location) }
        if let titlePlace = titleDetails.place, !titlePlace.isEmpty,
           (location.isEmpty || titleDetails.arrivalDate != nil),
           !queries.contains(titlePlace) { queries.append(titlePlace) }
        return queries
    }
    var arrivalDate: Date { titleDetails.arrivalDate ?? startDate }
    var placeDescription: String {
        if !location.isEmpty { return location }
        if let place = titleDetails.place { return "제목 장소 후보 · \(place)" }
        return "장소 없음"
    }
}

struct CalendarTitleDetails {
    let arrivalDate: Date?
    let place: String?

    static func parse(_ title: String, on eventDate: Date) -> CalendarTitleDetails {
        let pattern = #"(?<!\d)(오전|오후)?\s*(\d{1,2})시(?:\s*(\d{1,2})분?)?(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let fullRange = Range(match.range, in: title),
              let hourRange = Range(match.range(at: 2), in: title),
              let rawHour = Int(title[hourRange]) else {
            let place = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return CalendarTitleDetails(arrivalDate: nil, place: place.isEmpty ? nil : place)
        }
        let period = Range(match.range(at: 1), in: title).map { String(title[$0]) }
        let minute = Range(match.range(at: 3), in: title).flatMap { Int(title[$0]) } ?? 0
        guard (period == nil ? 0...23 : 1...12).contains(rawHour), (0...59).contains(minute) else {
            return CalendarTitleDetails(arrivalDate: nil, place: nil)
        }
        let hour = period == "오후" ? rawHour % 12 + 12 : (period == "오전" ? rawHour % 12 : rawHour)
        let day = Calendar.current.startOfDay(for: eventDate)
        let arrivalDate = Calendar.current.date(byAdding: .minute, value: hour * 60 + minute, to: day)
        let remaining = title.replacingCharacters(in: fullRange, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return CalendarTitleDetails(arrivalDate: arrivalDate, place: remaining.isEmpty ? nil : remaining)
    }
}

struct CalendarPlaceCandidate {
    let name: String
    let address: String
    let coordinate: CLLocationCoordinate2D
}

enum CalendarEventError: LocalizedError {
    case accessDenied
    case noLocation
    case placeNotFound

    var errorDescription: String? {
        switch self {
        case .accessDenied: "캘린더 읽기 권한이 필요합니다. iPhone 설정에서 허용해 주세요."
        case .noLocation: "캘린더 일정의 장소 입력칸이나 제목에 목적지를 적어 주세요."
        case .placeNotFound: "캘린더의 장소를 지도에서 찾지 못했습니다. 장소 입력칸에 더 구체적인 이름이나 주소를 적어 주세요."
        }
    }
}

final class CalendarEventService {
    private let store = EKEventStore()

    func upcomingEvents() async throws -> [CalendarEventOption] {
        let granted: Bool
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: granted = true
        case .notDetermined: granted = try await store.requestFullAccessToEvents()
        default: granted = false
        }
        guard granted else { throw CalendarEventError.accessDenied }

        let now = Date.now
        let end = Calendar.current.date(byAdding: .day, value: 14, to: now) ?? now
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter {
                !$0.isAllDay && $0.startDate > now &&
                !($0.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
            }
            .prefix(50)
            .map { event in
                CalendarEventOption(id: event.eventIdentifier ?? UUID().uuidString,
                                    title: event.title ?? "제목 없는 일정",
                                    startDate: event.startDate,
                                    location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            }
    }

    func findPlace(query: String) async throws -> CalendarPlaceCandidate {
        guard let first = try await findPlaces(query: query).first else {
            throw CalendarEventError.placeNotFound
        }
        return first
    }

    func findPlaces(query: String) async throws -> [CalendarPlaceCandidate] {
        guard !query.isEmpty else { throw CalendarEventError.noLocation }
        if let places = try? await findKakaoPlaces(query: query), !places.isEmpty { return places }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.55, longitude: 126.98),
                                            span: MKCoordinateSpan(latitudeDelta: 2, longitudeDelta: 2))
        guard let items = try? await MKLocalSearch(request: request).start().mapItems,
              !items.isEmpty else {
            throw CalendarEventError.placeNotFound
        }
        return items.prefix(5).map { item in
            CalendarPlaceCandidate(name: item.name ?? query,
                                   address: item.placemark.title ?? "",
                                   coordinate: item.placemark.coordinate)
        }
    }

    private func findKakaoPlaces(query: String) async throws -> [CalendarPlaceCandidate] {
        guard !LocalSecrets.kakaoRestAPIKey.isEmpty else { throw CalendarEventError.placeNotFound }
        var components = URLComponents(string: "https://dapi.kakao.com/v2/local/search/keyword.json")!
        components.queryItems = [URLQueryItem(name: "query", value: query),
                                 URLQueryItem(name: "size", value: "5")]
        var request = URLRequest(url: components.url!)
        request.setValue("KakaoAK \(LocalSecrets.kakaoRestAPIKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw CalendarEventError.placeNotFound
        }
        let documents = try JSONDecoder().decode(KakaoPlaceResponse.self, from: data).documents
        let places = documents.compactMap { place -> CalendarPlaceCandidate? in
            guard let latitude = Double(place.y), let longitude = Double(place.x) else { return nil }
            return CalendarPlaceCandidate(name: place.placeName,
                                          address: place.roadAddressName.isEmpty
                                            ? place.addressName : place.roadAddressName,
                                          coordinate: CLLocationCoordinate2D(latitude: latitude,
                                                                             longitude: longitude))
        }
        guard !places.isEmpty else {
            throw CalendarEventError.placeNotFound
        }
        return places
    }
}

private struct KakaoPlaceResponse: Decodable {
    struct Place: Decodable {
        let placeName: String
        let addressName: String
        let roadAddressName: String
        let x: String
        let y: String

        enum CodingKeys: String, CodingKey {
            case placeName = "place_name"
            case addressName = "address_name"
            case roadAddressName = "road_address_name"
            case x, y
        }
    }
    let documents: [Place]
}
