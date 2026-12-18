import ActivityKit
import AppIntents
import Foundation

struct SwitchJourneyRouteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "다른 경로 선택"
    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "경로 종류") var routeKind: String

    init() { activityKey = ""; routeKind = "" }
    init(activityKey: String, routeKind: JourneyRouteKind) {
        self.activityKey = activityKey
        self.routeKind = routeKind.rawValue
    }

    func perform() async throws -> some IntentResult {
        guard let chosen = JourneyRouteKind(rawValue: routeKind),
              let activity = Activity<JourneyActivityAttributes>.activities.first(where: {
                  ($0.activityState == .active || $0.activityState == .stale) &&
                  ($0.attributes.routineOccurrenceID ?? $0.attributes.calendarEventID ?? "manual") == activityKey
              }),
              activity.content.state.alternativeRouteKind == chosen else { return .result() }
        var state = activity.content.state
        state.requestedRouteKind = chosen
        state.statusMessage = "\(chosen.title) 확인 중…"
        await activity.update(ActivityContent(state: state, staleDate: nil))
        _ = try await RefreshJourneyIntent(activityKey: activityKey, routeKind: chosen).perform()
        return .result()
    }
}
