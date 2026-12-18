import ActivityKit
import AppIntents
import Foundation

private func matchingJourney(_ key: String) -> Activity<JourneyActivityAttributes>? {
    Activity<JourneyActivityAttributes>.activities.first {
        ($0.activityState == .active || $0.activityState == .stale) &&
        ($0.attributes.routineOccurrenceID ?? $0.attributes.calendarEventID ?? "manual") == key
    }
}

struct BoardRecommendedSubwayIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "추천 지하철 탑승 확인"
    static var openAppWhenRun = true
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        guard let activity = matchingJourney(activityKey),
              let subway = activity.content.state.subwayJourney else { return .result() }
        var state = activity.content.state
        state.subwayBoarded = true
        state.onLine5 = false
        state.awaitingSubwayTransfer = false
        state.selectedStationIndex = 0
        state.completedSubwaySegmentIndex = nil
        state.stationCandidateStart = 0
        state.needsStationSelection = false
        state.showsReason = false
        state.summary = "\(subway.lineName) \(subway.direction) · \(subway.alightingStation)역 하차 예정"
        state.departureGuidance = "\(subway.alightingStation)역에서 하차 · 필요할 때 재검색"
        state.reason = "\(subway.lineName) \(subway.direction) 탑승을 확인했습니다."
        state.shortReason = nil
        state.alternative = nil
        state.routeOptions = nil
        state.selectedRouteIndex = nil
        state.showsComparison = false
        state.selectedSeats = nil
        state.firstTransportConfirmed = false
        state.meetsTarget = false
        state.routeEstimateAvailable = false
        state.statusMessage = "\(subway.lineName) \(subway.direction) 탑승 확인 · 이동 중 재검색 가능"
        await activity.update(ActivityContent(state: state, staleDate: nil))
        return .result()
    }
}

struct BoardLine5Intent: LiveActivityIntent {
    static var title: LocalizedStringResource = "5호선 탑승 확인"
    static var openAppWhenRun = true
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        guard let activity = matchingJourney(activityKey),
              let journey = activity.content.state.line5Journey,
              (activity.content.state.awaitingSubwayTransfer ||
               activity.content.state.busPhase == .atStop ||
               activity.content.state.busJourney == nil) else { return .result() }
        var state = activity.content.state
        state.subwayBoarded = true
        state.onLine5 = true
        state.awaitingSubwayTransfer = false
        state.selectedStationIndex = 0
        state.completedSubwaySegmentIndex = nil
        state.stationCandidateStart = 0
        state.needsStationSelection = false
        state.summary = "5호선 \(journey.direction) · \(journey.alightingStation)역 하차"
        state.shortReason = nil
        state.statusMessage = nil
        await activity.update(ActivityContent(state: state, staleDate: nil))
        return .result()
    }
}

struct ShowStationCandidatesIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "현재 역 후보 보기"
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        guard let activity = matchingJourney(activityKey),
              (activity.content.state.onLine5 ? activity.content.state.line5Journey :
               activity.content.state.subwayJourney) != nil else { return .result() }
        var state = activity.content.state
        state.needsStationSelection = true
        state.statusMessage = "현재 역을 선택해 주세요"
        await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        return .result()
    }
}

struct MoveStationCandidatesIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "역 후보 이동"
    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "이동") var delta: Int

    init() { activityKey = ""; delta = 0 }
    init(activityKey: String, delta: Int) { self.activityKey = activityKey; self.delta = delta }

    func perform() async throws -> some IntentResult {
        guard let activity = matchingJourney(activityKey),
              let journey = activity.content.state.onLine5 ? activity.content.state.line5Journey :
                  activity.content.state.subwayJourney else { return .result() }
        var state = activity.content.state
        state.stationCandidateStart = min(max(0, state.stationCandidateStart + delta),
                                          max(0, journey.stations.count - 4))
        state.needsStationSelection = true
        await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        return .result()
    }
}

struct SelectJourneyStationIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "현재 역 선택"
    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "역 번호") var stationIndex: Int

    init() { activityKey = ""; stationIndex = 0 }
    init(activityKey: String, stationIndex: Int) {
        self.activityKey = activityKey
        self.stationIndex = stationIndex
    }

    func perform() async throws -> some IntentResult {
        guard let activity = matchingJourney(activityKey),
              let journey = activity.content.state.onLine5 ? activity.content.state.line5Journey :
                  activity.content.state.subwayJourney,
              journey.stations.indices.contains(stationIndex) else { return .result() }
        var state = activity.content.state
        state.selectedStationIndex = stationIndex
        state.needsStationSelection = false
        state.statusMessage = "\(journey.stations[stationIndex])역 선택 · 남은 경로 확인 중…"
        await activity.update(ActivityContent(state: state, staleDate: .now))
        await SubwayJourneyRefresh.update(activity, stationIndex: stationIndex)
        return .result()
    }
}
