import ActivityKit
import AppIntents
import Foundation

struct ShowJourneyGuidanceIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "경로 안내"
    static var description = IntentDescription("확인한 경로의 교통편 안내를 표시합니다.")

    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            guard state.showsDeparturePrompt, state.routeEstimateAvailable,
                  !state.awaitingLocation,
                  activity.content.staleDate.map({ $0 > .now }) ?? true else { continue }
            state.showsDeparturePrompt = false
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
            if let journey = SubwayArrivalUpdate.firstBoardingJourney(state) {
                await SubwayArrivalUpdate.refresh(activity, journey: journey)
            }
        }
        return .result()
    }
}

struct BoardBusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "버스 탑승 확인"
    static var description = IntentDescription("선택한 버스의 탑승을 확인합니다.")
    static var openAppWhenRun = true

    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "버스 노선") var routeName: String
    @Parameter(title: "버스 후보 번호") var optionIndex: Int

    init() { activityKey = ""; routeName = ""; optionIndex = 0 }
    init(activityKey: String, routeName: String, optionIndex: Int) {
        self.activityKey = activityKey
        self.routeName = routeName
        self.optionIndex = optionIndex
    }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            guard state.previewPhase == nil, !state.awaitingLocation,
                  !state.showsDeparturePrompt, !state.subwayBoarded,
                  state.busJourney != nil, state.busPhase == nil || state.busPhase == .approaching else { continue }
            if let options = state.busArrivals, !options.isEmpty {
                guard optionIndex == -1 ? options.contains(where: { $0.routeName == routeName }) :
                    (options.indices.contains(optionIndex) && options[optionIndex].routeName == routeName)
                else { continue }
                state.arrivalBeforeBusBoarding = state.expectedArrival
                state.seatsBeforeBusBoarding = state.selectedSeats
                if optionIndex >= 0 {
                    state.expectedArrival = options[optionIndex].expectedDestinationArrival
                    state.selectedSeats = options[optionIndex].seats
                } else {
                    state.selectedSeats = nil
                }
            } else {
                let names = state.summary.split(separator: "·").first?
                    .split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) } ?? []
                guard optionIndex == -1 ? names.contains(routeName) :
                    (names.indices.contains(optionIndex) && names[optionIndex] == routeName)
                else { continue }
                state.arrivalBeforeBusBoarding = state.expectedArrival
                state.seatsBeforeBusBoarding = state.selectedSeats
            }
            state.manuallyBoardedBus = routeName
            state.manuallyBoardedAt = .now
            state.busPhase = .moving
            state.busProgress = 0
            state.completedSubwaySegmentIndex = nil
            state.statusMessage = nil
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}

struct UndoBusBoardingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "버스 탑승 취소"
    static var description = IntentDescription("잘못 확인한 버스 탑승을 취소합니다.")

    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            guard state.manuallyBoardedBus != nil,
                  let boardedAt = state.manuallyBoardedAt,
                  Date.now.timeIntervalSince(boardedAt) < 120,
                  !state.subwayBoarded, !state.awaitingSubwayTransfer,
                  state.busPhase != .atStop else { continue }
            if let previous = state.arrivalBeforeBusBoarding { state.expectedArrival = previous }
            state.selectedSeats = state.seatsBeforeBusBoarding
            state.manuallyBoardedBus = nil
            state.manuallyBoardedAt = nil
            state.arrivalBeforeBusBoarding = nil
            state.seatsBeforeBusBoarding = nil
            state.busPhase = nil
            state.busProgress = nil
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}
