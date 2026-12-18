import ActivityKit
import Foundation

struct JourneyRouteOption: Codable, Hashable {
    let firstTransportName: String
    let summary: String
    let expectedArrival: Date
    let latestDeparture: Date
    let meetsTarget: Bool
    let firstTransportConfirmed: Bool
    let selectedSeats: Int?
    let reason: String
    let shortReason: String
    let departureGuidance: String
    let outdoorWaitMinutes: Int?
    let kakaoRank: Int
    let subwayJourney: SubwayJourneyContext?
    let line5Journey: SubwayJourneyContext?
    let hasBusThenSubway: Bool?
    let busJourney: BusJourneyContext?
    let busArrivals: [JourneyBusArrivalOption]?
    let routeDisplay: JourneyRouteDisplay?

    init(_ recommendation: RouteRecommendation, guidance: String? = nil) {
        firstTransportName = recommendation.selectedFirstTransport ?? recommendation.route.firstTransport
        summary = recommendation.summary
        expectedArrival = recommendation.expectedArrival
        latestDeparture = recommendation.latestDeparture
        meetsTarget = recommendation.meetsTarget
        firstTransportConfirmed = recommendation.boardingRank == 0
        selectedSeats = recommendation.selectedSeats
        reason = recommendation.reason
        shortReason = recommendation.shortReason
        departureGuidance = guidance ?? recommendation.actionGuidance()
        outdoorWaitMinutes = recommendation.outdoorWaitMinutes
        kakaoRank = recommendation.kakaoRank
        subwayJourney = recommendation.route.subwayJourney
        line5Journey = recommendation.route.line5Journey
        hasBusThenSubway = recommendation.route.firstBus != nil && recommendation.route.subwayJourney != nil
        busJourney = recommendation.route.busJourney
        busArrivals = recommendation.busArrivals
        routeDisplay = recommendation.route.routeDisplay
    }

}

struct JourneyActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var summary: String
        var expectedArrival: Date
        var latestDeparture: Date
        var meetsTarget: Bool
        var firstTransportConfirmed: Bool
        var kakaoRank: Int
        var selectedSeats: Int?
        var reason: String
        var shortReason: String? = nil
        var alternative: String?
        var checkedAt: Date
        var showsReason: Bool = false
        var statusMessage: String? = nil
        var locationCheckedAt: Date? = nil
        var locationAccuracyMeters: Int? = nil
        var awaitingLocation: Bool = false
        var showsDeparturePrompt: Bool = false
        var currentBusLeaveBy: Date? = nil
        var departureGuidance: String? = nil
        var subwayJourney: SubwayJourneyContext? = nil
        var line5Journey: SubwayJourneyContext? = nil
        var subwayArrivals: [SubwayArrivalOption]? = nil
        var subwayArrivalCheckedAt: Date? = nil
        var awaitingSubwayTransfer: Bool = false
        var onLine5: Bool = false
        var hasBusThenSubway: Bool? = nil
        var busJourney: BusJourneyContext? = nil
        var busArrivals: [JourneyBusArrivalOption]? = nil
        var routeDisplay: JourneyRouteDisplay? = nil
        var selectedRouteKind: JourneyRouteKind? = nil
        var alternativeRouteKind: JourneyRouteKind? = nil
        var requestedRouteKind: JourneyRouteKind? = nil
        var trafficDelayReason: String? = nil
        var busProgress: Double? = nil
        var busPhase: BusJourneyPhase? = nil
        var activeBusSegmentIndex: Int? = nil
        var manuallyBoardedBus: String? = nil
        var manuallyBoardedAt: Date? = nil
        var arrivalBeforeBusBoarding: Date? = nil
        var seatsBeforeBusBoarding: Int? = nil
        var simulatedLocation: Bool = false
        var roadCongestionNote: String? = nil
        var roadTrafficCheckedAt: Date? = nil
        var roadCongested: Bool? = nil
        var subwayBoarded: Bool = false
        var selectedStationIndex: Int? = nil
        var completedSubwaySegmentIndex: Int? = nil
        var stationCandidateStart: Int = 0
        var needsStationSelection: Bool = false
        var routeEstimateAvailable: Bool = true
        var destinationArrived: Bool = false
        var routeOptions: [JourneyRouteOption]? = nil
        var selectedRouteIndex: Int? = nil
        var showsComparison: Bool? = nil
        var previewPhase: JourneyPreviewPhase? = nil
    }

    let destinationName: String
    let destinationLatitude: Double
    let destinationLongitude: Double
    let arrivalTarget: Date
    let marginMinutes: Int
    var calendarEventID: String? = nil
    var preliminaryStart: Date? = nil
    var routineOccurrenceID: String? = nil
}

enum JourneyPreviewPhase: String, Codable, Hashable {
    case eventReminder, beforeDeparture, beforeBoarding, onBus, busAlighting
    case transferring, onSubway, subwayAlighting, finalWalk, dataUnavailable
}
