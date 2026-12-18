import ActivityKit
import AppIntents
import Foundation

struct ToggleJourneyPageIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "경로 안내 화면 전환"
    static var description = IntentDescription("추천 경로와 선택 근거를 전환합니다.")

    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            var state = activity.content.state
            state.showsReason.toggle()
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        return .result()
    }
}
