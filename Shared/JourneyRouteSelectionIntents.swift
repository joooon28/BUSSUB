import ActivityKit
import AppIntents
import Foundation

struct ShowJourneyComparisonIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "경로 비교"
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            guard (state.routeOptions?.count ?? 0) > 1 else { continue }
            state.showsComparison = !(state.showsComparison ?? false)
            state.showsReason = false
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}

struct SelectJourneyRouteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "안내 경로 변경"
    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "경로 번호") var routeIndex: Int

    init() { activityKey = ""; routeIndex = 0 }
    init(activityKey: String, routeIndex: Int) {
        self.activityKey = activityKey
        self.routeIndex = routeIndex
    }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            guard let options = state.routeOptions, options.indices.contains(routeIndex),
                  state.routeEstimateAvailable, activity.content.staleDate.map({ $0 > .now }) ?? true else { continue }
            let chosen = options[routeIndex]
            state.summary = chosen.summary
            state.expectedArrival = chosen.expectedArrival
            state.latestDeparture = chosen.latestDeparture
            state.meetsTarget = chosen.meetsTarget
            state.firstTransportConfirmed = chosen.firstTransportConfirmed
            state.selectedSeats = chosen.selectedSeats
            state.reason = chosen.reason
            state.shortReason = chosen.shortReason
            state.departureGuidance = chosen.departureGuidance
            state.kakaoRank = chosen.kakaoRank
            state.alternative = options.enumerated().first(where: { $0.offset != routeIndex })?.element.summary
            if !state.subwayBoarded {
                state.subwayJourney = chosen.subwayJourney
                state.line5Journey = chosen.line5Journey
                state.hasBusThenSubway = chosen.hasBusThenSubway
                state.busJourney = chosen.busJourney
                state.busArrivals = chosen.busArrivals
                state.routeDisplay = chosen.routeDisplay
                state.busPhase = nil
                state.busProgress = nil
            }
            state.selectedRouteIndex = routeIndex
            state.showsComparison = false
            state.showsReason = false
            state.statusMessage = "선택한 경로로 안내를 변경했습니다"
            state.roadCongestionNote = nil
            state.roadTrafficCheckedAt = nil
            state.roadCongested = nil
            state.trafficDelayReason = nil
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}
