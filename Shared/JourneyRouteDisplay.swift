import Foundation

enum JourneyRouteKind: String, Codable, Hashable {
    case metropolitanLine2, misaLine5

    var title: String {
        switch self {
        case .metropolitanLine2: "광역버스 경로"
        case .misaLine5: "5호선 경로"
        }
    }
}

struct JourneyBusArrivalOption: Codable, Hashable {
    let routeName: String
    let minutesUntilArrival: Int
    let seats: Int?
    let expectedDestinationArrival: Date
}

enum JourneyRouteMode: String, Codable, Hashable {
    case walking, localBus, metropolitanBus, subway2, subway5, otherSubway
}

struct JourneyRouteSegment: Codable, Hashable {
    let mode: JourneyRouteMode
    let label: String
    let distanceMeters: Int
    let boardingStop: String?
    let alightingStop: String?
    var busRoutes: [String]? = nil
    var busPoints: [BusJourneyPoint]? = nil
    var plannedTravelSeconds: Int? = nil
}

struct JourneyRouteDisplay: Codable, Hashable {
    let segments: [JourneyRouteSegment]

    var totalMeters: Int { segments.reduce(0) { $0 + max(0, $1.distanceMeters) } }

    func fraction(at segmentIndex: Int, progress: Double) -> Double {
        guard totalMeters > 0, segments.indices.contains(segmentIndex) else { return 0 }
        let before = segments.prefix(segmentIndex).reduce(0) { $0 + max(0, $1.distanceMeters) }
        return min(1, max(0, Double(before + Int(Double(max(0, segments[segmentIndex].distanceMeters)) *
            min(1, max(0, progress)))) / Double(totalMeters)))
    }

    var firstBusIndex: Int? {
        segments.firstIndex { $0.mode == .localBus || $0.mode == .metropolitanBus }
    }

    var line2Index: Int? { segments.firstIndex { $0.mode == .subway2 } }
    var line5Index: Int? { segments.firstIndex { $0.mode == .subway5 } }

    var firstBusNextStep: String? {
        guard let bus = firstBusIndex else { return nil }
        return segments.dropFirst(bus + 1).first(where: { $0.mode != .walking })?.label
    }
}
