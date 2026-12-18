#if DEBUG
import ActivityKit
import SwiftUI

private extension JourneyPreviewPhase {
    static let allStages: [Self] = [
        .eventReminder, .beforeDeparture, .beforeBoarding, .onBus, .busAlighting,
        .transferring, .onSubway, .subwayAlighting, .finalWalk, .dataUnavailable
    ]

    var title: String {
        switch self {
        case .eventReminder: "00 일정 알림 · 경로 확인 전"
        case .beforeDeparture: "01 출발 전"
        case .beforeBoarding: "02 승차 전"
        case .onBus: "03 버스 이동 중"
        case .busAlighting: "04 버스 하차 전"
        case .transferring: "05 지하철 승차 전"
        case .onSubway: "06 지하철 이동 중"
        case .subwayAlighting: "07 지하철 하차 전"
        case .finalWalk: "08 목적지까지 도보"
        case .dataUnavailable: "09 정보 확인 불가"
        }
    }
}

struct LiveActivityTestView: View {
    private let previewID = "bussub.preview.journey"
    @State private var selectedPhase: JourneyPreviewPhase?
    @State private var message = "단계를 누른 뒤 iPhone 잠금화면에서 확인하세요."

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Figma Live Activity 시안입니다. 경로 막대의 지나온 부분은 neutral/700입니다. 시간·교통 정보와 단계 전환은 화면 확인용 예시입니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach(JourneyPreviewPhase.allStages, id: \.self) { phase in
                        Button {
                            Task { await show(phase) }
                        } label: {
                            HStack {
                                Text(phase.title)
                                Spacer()
                                if selectedPhase == phase { Image(systemName: "checkmark") }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("테스트 종료", role: .destructive) {
                        Task { await endPreview() }
                    }
                    .buttonStyle(.bordered)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("화면 테스트")
        }
        .preferredColorScheme(.dark)
    }

    @MainActor
    private func show(_ phase: JourneyPreviewPhase) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "설정에서 BUSSUB의 Live Activity를 허용해 주세요."
            return
        }
        for activity in Activity<JourneyActivityAttributes>.activities where
            activity.attributes.calendarEventID == "preview-awaiting-location" {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let now = Date()
        let target = now.addingTimeInterval(100 * 60)
        var state = JourneyActivityAttributes.ContentState(
            summary: "목적지 건물까지 이동", expectedArrival: target.addingTimeInterval(-10 * 60),
            latestDeparture: now.addingTimeInterval(36 * 60),
            meetsTarget: true, firstTransportConfirmed: true, kakaoRank: 0,
            selectedSeats: nil, reason: "목적지 건물 예상 도착 시각으로 여유를 계산했습니다.",
            alternative: nil, checkedAt: now,
            awaitingLocation: phase == .eventReminder,
            previewPhase: phase
        )
        if phase == .dataUnavailable { state.routeEstimateAvailable = false }
        let content = ActivityContent(state: state, staleDate: nil)
        do {
            if let activity = Activity<JourneyActivityAttributes>.activities.first(where: {
                $0.attributes.calendarEventID == previewID
            }) {
                await activity.update(content)
            } else {
                let attributes = JourneyActivityAttributes(
                    destinationName: "서강대 마태오관 · 목적지 예시", destinationLatitude: 37.5513,
                    destinationLongitude: 126.9401, arrivalTarget: target,
                    marginMinutes: 10, calendarEventID: previewID
                )
                _ = try Activity<JourneyActivityAttributes>.request(
                    attributes: attributes, content: content, pushType: nil
                )
            }
            selectedPhase = phase
            message = "\(phase.title) 표시 중 · 잠금화면을 확인하세요."
        } catch {
            message = "테스트 표시 실패: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func endPreview() async {
        for activity in Activity<JourneyActivityAttributes>.activities where
            activity.attributes.calendarEventID == previewID ||
            activity.attributes.calendarEventID == "preview-awaiting-location" {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        selectedPhase = nil
        message = "테스트 Live Activity를 종료했습니다."
    }
}
#endif
