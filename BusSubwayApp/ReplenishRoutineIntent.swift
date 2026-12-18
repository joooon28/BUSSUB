import AppIntents
import Foundation

struct ReplenishRoutineIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "BUSSUB 반복 안내 갱신"
    static var description = IntentDescription("저장된 반복 일정의 다음 준비 Live Activity를 예약합니다.")

    func perform() async throws -> some IntentResult {
        let service = RecurringRoutineService()
        if service.needsReschedule() {
            _ = try await service.schedule(RecurringRoutine.load())
        } else if service.shouldReplenish() {
            _ = try await service.replenish()
        }
        return .result()
    }
}

struct BUSSUBShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ReplenishRoutineIntent(),
            phrases: ["\(.applicationName) 반복 안내 갱신"],
            shortTitle: "반복 안내 갱신",
            systemImageName: "calendar.badge.clock"
        )
    }
}
