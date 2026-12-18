import ActivityKit
import SwiftUI
import WidgetKit

struct JourneyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JourneyActivityAttributes.self) { context in
            if let phase = context.state.previewPhase {
                previewCard(context, phase: phase)
            } else {
                RealJourneyCard(context: context)
            }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.awaitingLocation ? "현재 위치 확인" : context.state.summary)
                }
            } compactLeading: {
                Image(systemName: "tram.fill")
            } compactTrailing: {
                Text(context.state.awaitingLocation ? "위치" :
                     context.state.subwayBoarded ? "이동" :
                     context.state.meetsTarget ? "출발" : "확인")
            } minimal: {
                Image(systemName: "tram.fill")
            }
        }
    }

    private func previewCard(_ context: ActivityViewContext<JourneyActivityAttributes>,
                             phase: JourneyPreviewPhase) -> some View {
        FigmaJourneyPreviewCard(context: context, phase: phase)
    }


}

private struct FigmaJourneyPreviewCard: View {
    let context: ActivityViewContext<JourneyActivityAttributes>
    let phase: JourneyPreviewPhase

    private let busRed = Color(red: 230.0/255.0, green: 0, blue: 18.0/255.0)
    private let trainGreen = Color(red: 0, green: 162.0/255.0, blue: 63.0/255.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 8)
            if phase != .eventReminder {
                progressBar
                    .frame(height: 31)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 12)
            }
            footer
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .frame(height: 160, alignment: .topLeading)
        .foregroundStyle(Color("Neutral10"))
        .activityBackgroundTint(Color("Neutral900"))
        .activitySystemActionForegroundColor(Color("Neutral10"))
    }

    @ViewBuilder private var header: some View {
        switch phase {
        case .eventReminder:
            VStack(alignment: .leading, spacing: 10) {
                Text("서강대 마태오관").font(.system(size: 14, weight: .medium))
                (Text("12:00까지 ").foregroundColor(Color("Yellow500")) + Text("기말 시험"))
                    .font(.system(size: 20, weight: .medium))
            }.padding(4)
        case .beforeDeparture:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("서강대 마태오관").font(.system(size: 14, weight: .medium))
                    Spacer()
                    marginLabel("10분 전 도착 예상")
                }
                (Text("10:36 이전").foregroundColor(Color("Yellow500")) + Text("에는 출발하세요"))
                    .font(.system(size: 20, weight: .medium))
            }.padding(4)
        case .beforeBoarding:
            transportRows(icon: "bus.fill", color: busRed,
                          rows: [("9302", "5분 후 (39석)", "10분 전 도착 예상"),
                                 ("9302-1", "21분 후 (70석)", "8분 지각 예상")])
        case .transferring:
            transportRows(icon: "tram.fill", color: trainGreen,
                          rows: [("외선 · 성수 방면", "3분 후 도착", "10분 전 도착 예상"),
                                 ("성수 종착", "10분 후 도착", "행선지 확인 필요")])
        case .onBus:
            statusHeader(icon: "bus.fill", color: busRed, title: "약 45분 소요 예상",
                         detail: "잠실역 환승센터(지하) 가는 중", next: "하차 후 2호선 탑승",
                         margin: "정시 도착 예상")
        case .busAlighting:
            statusHeader(icon: "bus.fill", color: busRed, title: "이번에 내리세요!",
                         detail: "잠실역 환승센터(지하) 하차", next: "하차 후 2호선 탑승",
                         margin: "10분 전 도착 예상")
        case .onSubway:
            statusHeader(icon: "tram.fill", color: trainGreen, title: "하차까지 2개 남았어요",
                         detail: "아현역 도착", next: nil, margin: "10분 전 도착 예상")
        case .subwayAlighting:
            statusHeader(icon: "tram.fill", color: trainGreen, title: "이번에 내리세요!",
                         detail: "신촌역 하차", next: "오른쪽 문으로 내리세요",
                         margin: "10분 전 도착 예상")
        case .finalWalk:
            statusHeader(icon: "figure.walk", color: trainGreen, title: "건물까지 도보 10분",
                         detail: "서강대 마태오관으로 이동하세요", next: nil,
                         margin: "10분 전 도착 예상")
        case .dataUnavailable:
            statusHeader(icon: "location.slash.fill", color: Color("Neutral700"),
                         title: "현재 위치 확인 불가", detail: "마지막 확인 결과를 표시 중",
                         next: "위치를 다시 확인하세요", margin: "이전 결과")
        }
    }

    private func marginLabel(_ value: String) -> some View {
        Text(value).font(.system(size: 12)).foregroundStyle(Color("Yellow500"))
            .lineLimit(1).minimumScaleFactor(0.8)
    }

    private func transportRows(icon: String, color: Color,
                               rows: [(String, String, String)]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 24, weight: .medium))
                .frame(width: 44, height: 44)
                .background(color, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text(rows[index].0)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(color, in: RoundedRectangle(cornerRadius: 8))
                        Text(rows[index].1).foregroundStyle(Color("Neutral10"))
                        Text(rows[index].2).foregroundStyle(Color("Yellow500"))
                        if phase == .beforeBoarding {
                            Spacer(minLength: 2)
                            Button(intent: PreviewJourneyIntent(activityKey: key, phase: JourneyPreviewPhase.onBus.rawValue)) {
                                Text("탑승")
                                    .foregroundStyle(Color("Neutral800"))
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(rows[index].0) 탑승")
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.7)
                }
            }.padding(.top, 2)
        }.padding(4)
    }

    private func statusHeader(icon: String, color: Color, title: String, detail: String,
                              next: String?, margin: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 24, weight: .medium))
                .frame(width: 44, height: 44)
                .background(color, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).font(.system(size: 12, weight: .medium))
                if let next { Text(next).font(.system(size: 12, weight: .medium)) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            marginLabel(margin)
        }.padding(4)
    }

    private var progressBar: some View {
        JourneyRouteTrack(display: Self.sampleRouteDisplay, progress: progress)
    }

    private static let sampleRouteDisplay = JourneyRouteDisplay(segments: [
        .init(mode: .localBus, label: "50", distanceMeters: 1_200,
              boardingStop: "미사강변리버스위트칸타빌.리슈빌", alightingStop: "미사역"),
        .init(mode: .subway5, label: "5호선", distanceMeters: 20_000,
              boardingStop: "미사", alightingStop: "왕십리"),
        .init(mode: .subway2, label: "2호선", distanceMeters: 16_000,
              boardingStop: "왕십리", alightingStop: "신촌")
    ])

    private var progress: CGFloat {
        switch phase {
        case .eventReminder, .beforeDeparture: 0
        case .beforeBoarding: 0.065
        case .onBus: 0.30
        case .busAlighting, .transferring: 0.43
        case .onSubway: 0.73
        case .subwayAlighting: 0.845
        case .finalWalk: 0.94
        case .dataUnavailable: 0.43
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if phase != .eventReminder {
                Text("11:50 도착")
                if phase != .beforeDeparture { Text("1시간 19분 남음") }
            }
            Spacer(minLength: 2)
            if phase == .eventReminder {
                Button(intent: PreviewJourneyIntent(activityKey: key, phase: JourneyPreviewPhase.beforeDeparture.rawValue)) {
                    Text("경로 확인")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color("Neutral800"))
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            } else if phase == .beforeDeparture {
                Button(intent: PreviewJourneyIntent(activityKey: key, phase: JourneyPreviewPhase.beforeBoarding.rawValue)) {
                    Text("경로 안내")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color("Neutral800"))
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            } else {
                Text("10:00 조회")
                if let next = nextPhase {
                    Button(intent: PreviewJourneyIntent(activityKey: key, phase: next.rawValue)) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 17))
                            .frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("다음 테스트 화면")
                }
                if phase == .onBus {
                    Button(intent: PreviewJourneyIntent(activityKey: key, phase: JourneyPreviewPhase.beforeBoarding.rawValue)) {
                        Text("탑승 취소")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Color("Neutral300"))
    }

    private var key: String { context.attributes.calendarEventID ?? "bussub.preview.journey" }

    private var nextPhase: JourneyPreviewPhase? {
        switch phase {
        case .eventReminder: .beforeDeparture
        case .beforeDeparture: .beforeBoarding
        case .beforeBoarding: .onBus
        case .onBus: .busAlighting
        case .busAlighting: .transferring
        case .transferring: .onSubway
        case .onSubway: .subwayAlighting
        case .subwayAlighting: .finalWalk
        case .finalWalk, .dataUnavailable: nil
        }
    }
}

private struct RealJourneyCard: View {
    let context: ActivityViewContext<JourneyActivityAttributes>

    private var state: JourneyActivityAttributes.ContentState { context.state }
    private var firstBusColor: Color {
        (state.activeBusSegmentIndex ?? state.routeDisplay?.firstBusIndex)
            .flatMap { state.routeDisplay?.segments[$0].mode } == .localBus
            ? Color(red: 48.0/255.0, green: 69.0/255.0, blue: 131.0/255.0)
            : Color(red: 230.0/255.0, green: 0, blue: 18.0/255.0)
    }
    private var key: String {
        context.attributes.routineOccurrenceID ?? context.attributes.calendarEventID ?? "manual"
    }
    private var marginText: String {
        guard state.routeEstimateAvailable else { return "이전 결과" }
        let minutes = Int(floor(context.attributes.arrivalTarget.timeIntervalSince(state.expectedArrival) / 60))
        if minutes < 0 { return "\(-minutes)분 지각 예상" }
        if minutes == 0 { return "정시 도착 예상" }
        return "\(minutes)분 전 도착 예상"
    }
    private var routeName: String { String(state.summary.split(separator: "·").first ?? "버스").trimmingCharacters(in: .whitespaces) }
    private var singleBusRoute: String? {
        let names = state.busArrivals?.map(\.routeName) ??
            routeName.split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) }
        let unique = Set(names)
        return unique.count == 1 ? unique.first : nil
    }
    private var firstSubwayJourney: SubwayJourneyContext? {
        if state.awaitingSubwayTransfer,
           let line2 = state.routeDisplay?.line2Index,
           let line5 = state.routeDisplay?.line5Index {
            return line2 > line5 ? state.subwayJourney : state.line5Journey
        }
        let mode = state.routeDisplay?.segments.first(where: {
            $0.mode == .subway2 || $0.mode == .subway5 || $0.mode == .otherSubway
        })?.mode
        switch mode {
        case .subway2: return state.subwayJourney
        case .subway5: return state.line5Journey
        default: return nil
        }
    }
    private var firstUnsupportedSubway: JourneyRouteSegment? {
        guard state.busJourney == nil else { return nil }
        let first = state.routeDisplay?.segments.first(where: { $0.mode != .walking })
        return first?.mode == .otherSubway ? first : nil
    }
    private var nextTransitAfterSubway: JourneyRouteSegment? {
        guard let index = state.completedSubwaySegmentIndex,
              let segments = state.routeDisplay?.segments else { return nil }
        return segments.dropFirst(index + 1).first(where: { $0.mode != .walking })
    }
    private var nextBusAfterSubway: JourneyRouteSegment? {
        nextTransitAfterSubway.flatMap {
            $0.mode == .localBus || $0.mode == .metropolitanBus ? $0 : nil
        }
    }
    private var trafficNote: String? {
        guard let note = state.roadCongestionNote,
              let checked = state.roadTrafficCheckedAt,
              Date.now.timeIntervalSince(checked) < 600,
              !context.isStale else { return nil }
        return note
    }
    private var progress: CGFloat {
        guard let display = state.routeDisplay else { return 0 }
        if state.destinationArrived { return 1 }
        if let bus = state.activeBusSegmentIndex, state.busPhase != nil {
            return CGFloat(display.fraction(at: bus,
                progress: state.busPhase == .atStop ? 1 : (state.busProgress ?? 0)))
        }
        if let index = state.completedSubwaySegmentIndex {
            return CGFloat(display.fraction(at: index, progress: 1))
        }
        if state.awaitingSubwayTransfer {
            let completed = (display.line5Index ?? -1) > (display.line2Index ?? Int.max)
                ? display.line2Index : display.line5Index
            if let completed {
                return CGFloat(display.fraction(at: completed, progress: 1))
            }
        }
        if state.subwayBoarded,
           let journey = state.onLine5 ? state.line5Journey : state.subwayJourney,
           let index = state.selectedStationIndex,
           let segment = state.onLine5 ? display.line5Index : display.line2Index {
            return CGFloat(display.fraction(at: segment,
                progress: Double(index) / Double(max(1, journey.stations.count - 1))))
        }
        if state.busJourney != nil, let bus = state.activeBusSegmentIndex ?? display.firstBusIndex {
            return CGFloat(display.fraction(at: bus,
                progress: state.busPhase == .atStop ? 1 : (state.busProgress ?? 0)))
        }
        if !state.subwayBoarded { return 0 }
        if let line = display.segments.firstIndex(where: {
            $0.mode == .subway2 || $0.mode == .subway5
        }) {
            return CGFloat(display.fraction(at: line, progress: 0))
        }
        return 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                if !state.awaitingLocation, let display = state.routeDisplay {
                    JourneyRouteTrack(display: display, progress: progress)
                        .frame(height: 20)
                }
                footer
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .frame(height: 160, alignment: .topLeading)
        .foregroundStyle(Color("Neutral10"))
        .activityBackgroundTint(Color("Neutral900"))
        .activitySystemActionForegroundColor(Color("Neutral10"))
    }

    @ViewBuilder private var header: some View {
        if state.destinationArrived {
            statusHeader(icon: "checkmark", color: Color(red: 0, green: 162.0/255.0,
                        blue: 63.0/255.0), title: "목적지에 도착했어요",
                         detail: context.attributes.destinationName, next: nil)
        } else if state.awaitingLocation {
            VStack(alignment: .leading, spacing: 10) {
                Text(context.attributes.destinationName)
                    .font(.system(size: 14, weight: .medium)).lineLimit(1)
                (Text(context.attributes.arrivalTarget.formatted(.dateTime.hour().minute()) + "까지 ")
                    .foregroundColor(Color("Yellow500")) + Text("도착할 일정"))
                    .font(.system(size: 20, weight: .medium)).lineLimit(1)
                if let message = state.statusMessage {
                    Text(message).font(.system(size: 11))
                        .foregroundStyle(Color("Neutral300"))
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
        } else if (!state.routeEstimateAvailable || context.isStale) && !state.subwayBoarded &&
                  state.busJourney == nil && !state.awaitingSubwayTransfer &&
                  state.completedSubwaySegmentIndex == nil {
            statusHeader(icon: "location.slash.fill", color: Color("Neutral700"),
                         title: "경로를 다시 확인하세요",
                         detail: state.statusMessage ?? "최근 경로 정보를 확인할 수 없습니다",
                         next: nil)
        } else if state.showsDeparturePrompt {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(context.attributes.destinationName).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(marginText).foregroundStyle(Color("Yellow500"))
                }.font(.system(size: 12))
                let departure = state.currentBusLeaveBy ?? state.latestDeparture
                (Text(departure.formatted(.dateTime.hour().minute()) + " 이전")
                    .foregroundColor(Color("Yellow500")) + Text("에는 출발하세요"))
                    .font(.system(size: 20, weight: .medium)).lineLimit(1)
            }
        } else if state.awaitingSubwayTransfer {
            if let journey = firstSubwayJourney {
                subwayBoardingHeader(journey)
            } else {
                statusHeader(icon: "tram.fill", color: Color("Neutral700"),
                             title: "다음 지하철로 환승하세요",
                             detail: "승차 위치를 확인하세요", next: nil)
            }
        } else if nextBusAfterSubway != nil, state.busJourney != nil {
            busBoardingHeader
        } else if state.completedSubwaySegmentIndex != nil,
                  let nextTransit = nextTransitAfterSubway {
            statusHeader(icon: "tram.fill", color: Color("Neutral700"),
                         title: "\(nextTransit.label)으로 환승하세요",
                         detail: nextTransit.boardingStop.map { "\($0) 탑승" } ?? "승차 위치를 확인하세요",
                         next: nil)
        } else if state.completedSubwaySegmentIndex != nil {
            statusHeader(icon: "figure.walk", color: Color("Neutral700"),
                         title: state.summary.hasPrefix("목적지까지 도보") ? state.summary :
                            "지하철에서 내려 이동하세요",
                         detail: context.attributes.destinationName,
                         next: nil)
        } else if state.subwayBoarded,
                  let journey = state.onLine5 ? state.line5Journey : state.subwayJourney {
            let current = min(max(0, state.selectedStationIndex ?? 0), max(0, journey.stations.count - 1))
            let remaining = max(0, journey.stations.count - current - 1)
            statusHeader(icon: "tram.fill", color: state.onLine5 ?
                Color(red: 0.60, green: 0.39, blue: 0.70) :
                Color(red: 0, green: 162.0/255.0, blue: 63.0/255.0),
                         title: remaining == 0 ? "이번에 내리세요!" : "하차까지 \(remaining)개 남았어요",
                         detail: "\(journey.alightingStation)역 하차",
                         next: nil)
        } else if state.busPhase == .atStop, let journey = firstSubwayJourney {
            subwayBoardingHeader(journey)
        } else if let phase = state.busPhase, let bus = state.busJourney,
                  phase != .approaching {
            busRideHeader(phase: phase, bus: bus)
        } else if state.busJourney != nil {
            busBoardingHeader
        } else if let journey = firstSubwayJourney {
            subwayBoardingHeader(journey)
        } else if let first = firstUnsupportedSubway {
            statusHeader(icon: "tram.fill", color: Color("Neutral700"),
                         title: "\(first.label) 탑승",
                         detail: [first.boardingStop.map { "\($0) 탑승" },
                                  first.alightingStop.map { "\($0) 하차" }]
                            .compactMap { $0 }.joined(separator: " · "), next: nil)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(context.attributes.destinationName).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(marginText).foregroundStyle(Color("Yellow500"))
                }.font(.system(size: 12))
                (Text(state.latestDeparture.formatted(.dateTime.hour().minute()) + " 이전")
                    .foregroundColor(Color("Yellow500")) + Text("에는 출발하세요"))
                    .font(.system(size: 20, weight: .medium)).lineLimit(1)
            }
        }
    }

    private func marginText(for arrival: Date) -> String {
        guard !context.isStale, state.routeEstimateAvailable else { return "이전 결과" }
        let minutes = Int(floor(context.attributes.arrivalTarget.timeIntervalSince(arrival) / 60))
        if minutes < 0 { return "\(-minutes)분 지각 예상" }
        if minutes == 0 { return "정시 도착 예상" }
        return "\(minutes)분 전 도착 예상"
    }

    private var busBoardingHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            statusIcon("bus.fill", color: firstBusColor)
            VStack(alignment: .leading, spacing: 6) {
                if let options = state.busArrivals, !options.isEmpty {
                    ForEach(Array(options.prefix(2).enumerated()), id: \.offset) { index, option in
                        HStack(spacing: 6) {
                            busRouteChip(option.routeName)
                            let elapsed = max(0, Int(Date.now.timeIntervalSince(state.checkedAt) / 60))
                            let minutes = max(0, option.minutesUntilArrival - elapsed)
                            Text(context.isStale ? "이전 조회" :
                                 "\(minutes)분 후" + (option.seats.map { " (\($0)석)" } ?? ""))
                                .foregroundStyle(Color("Neutral10"))
                            Text(marginText(for: option.expectedDestinationArrival))
                                .foregroundStyle(Color("Yellow500"))
                            Spacer(minLength: 2)
                            if singleBusRoute == nil {
                                busBoardButton(option.routeName, index: index)
                            }
                        }
                        .font(.system(size: 11))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                } else {
                    ForEach(Array(routeName.split(separator: "/").prefix(2).enumerated()), id: \.offset) { index, name in
                        HStack(spacing: 6) {
                            busRouteChip(String(name))
                            Text("도착 정보 미확인")
                                .font(.system(size: 11))
                                .foregroundStyle(Color("Neutral300"))
                            Spacer(minLength: 2)
                            if singleBusRoute == nil {
                                busBoardButton(String(name), index: index)
                            }
                        }.lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                if let trafficNote {
                    Text(trafficNote)
                        .font(.system(size: 11))
                        .foregroundStyle(state.roadCongested == true ? Color("Yellow500") : Color("Neutral300"))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
    }

    private func busRouteChip(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color("Neutral10"))
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(firstBusColor, in: RoundedRectangle(cornerRadius: 8))
    }

    private func subwayBoardingHeader(_ journey: SubwayJourneyContext) -> some View {
        let color = journey.lineName == "5호선" ?
            Color(red: 0.60, green: 0.39, blue: 0.70) :
            Color(red: 0, green: 162.0/255.0, blue: 63.0/255.0)
        let fresh = state.subwayArrivalCheckedAt.map { Date.now.timeIntervalSince($0) < 90 } == true &&
            !context.isStale
        return HStack(alignment: .top, spacing: 10) {
            statusIcon("tram.fill", color: color)
            VStack(alignment: .leading, spacing: 6) {
                if fresh, let arrivals = state.subwayArrivals, !arrivals.isEmpty {
                    ForEach(Array(arrivals.prefix(2).enumerated()), id: \.offset) { _, arrival in
                        let elapsed = Int(Date.now.timeIntervalSince(state.subwayArrivalCheckedAt ?? .now))
                        let minutes = Int(ceil(Double(max(0, arrival.secondsUntilArrival - elapsed)) / 60))
                        HStack(spacing: 5) {
                            subwayRouteChip(journey, color: color)
                            Text("\(arrival.destination)행")
                                .foregroundStyle(Color("Neutral10"))
                            Text(minutes == 0 ? "곧 도착" : "\(minutes)분 후")
                                .foregroundStyle(Color("Neutral10"))
                            Text(marginText).foregroundStyle(Color("Yellow500"))
                        }
                        .font(.system(size: 11))
                    }
                } else {
                    HStack(spacing: 6) {
                        subwayRouteChip(journey, color: color)
                        Text(state.subwayArrivals == nil ? "열차 도착 정보 조회 실패" :
                            state.subwayArrivals?.isEmpty == true ? "조회된 열차 없음" :
                            "열차 도착 정보 갱신 필요")
                            .foregroundStyle(Color("Neutral300"))
                    }.font(.system(size: 11))
                }
                Text("\(journey.boardingStation)역 탑승 · \(journey.alightingStation)역 하차")
                    .font(.system(size: 10))
                    .foregroundStyle(Color("Neutral300"))
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func subwayRouteChip(_ journey: SubwayJourneyContext, color: Color) -> some View {
        Text("\(journey.lineName) \(journey.direction)")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color("Neutral10"))
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(color, in: RoundedRectangle(cornerRadius: 8))
    }

    private func busBoardButton(_ name: String, index: Int) -> some View {
        Button(intent: BoardBusIntent(activityKey: key, routeName: name, optionIndex: index)) {
            Text("탑승")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color("Neutral800"))
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) 버스 탑승 확인")
    }

    private func busRideHeader(phase: BusJourneyPhase, bus: BusJourneyContext) -> some View {
        let remaining = Int(ceil(Double(bus.plannedTravelSeconds ?? 0) *
            (1 - min(1, max(0, state.busProgress ?? 0))) / 60))
        let title = phase == .atStop ? "이번에 내리세요!" :
            bus.plannedTravelSeconds == nil ? "하차 정류장으로 이동 중" : "약 \(max(1, remaining))분 소요 예상"
        let next = state.routeDisplay?.firstBusNextStep.map { "하차 후 \($0) 탑승" } ??
            "하차 후 다음 경로를 확인하세요"
        return HStack(alignment: .top, spacing: 8) {
            statusIcon("bus.fill", color: firstBusColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text("\(bus.alightingStop) 하차")
                Text(next)
            }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 2)
            VStack(alignment: .trailing, spacing: 4) {
                Text(marginText)
                if let reason = state.trafficDelayReason {
                    Text(reason)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Color("Yellow500"))
            .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func statusIcon(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 24, weight: .medium))
            .frame(width: 44, height: 44)
            .background(color, in: RoundedRectangle(cornerRadius: 13))
    }

    private func statusHeader(icon: String, color: Color, title: String,
                              detail: String, next: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            statusIcon(icon, color: color)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).font(.system(size: 12, weight: .medium))
                if let next { Text(next).font(.system(size: 12, weight: .medium)) }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            Text(state.destinationArrived ?
                 marginText.replacingOccurrences(of: " 예상", with: "") : marginText)
                .font(.system(size: 12))
                .foregroundStyle(Color("Yellow500"))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if !state.awaitingLocation {
                Text(state.expectedArrival.formatted(.dateTime.hour().minute()) + " 도착")
                if !state.destinationArrived {
                    Text("\(max(0, Int(ceil(state.expectedArrival.timeIntervalSince(.now) / 60))))분 남음")
                }
            }
            Spacer(minLength: 4)
            if state.destinationArrived {
                Text("도착 완료")
            } else if state.awaitingLocation {
                Button(intent: RefreshJourneyIntent(activityKey: key)) {
                    Text(state.statusMessage == "현재 위치와 경로 확인 중…" ? "확인 중" :
                         state.routeEstimateAvailable ? "경로 확인" : "다시 확인")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color("Neutral800"))
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            } else if state.showsDeparturePrompt && state.routeEstimateAvailable && !context.isStale {
                Button(intent: ShowJourneyGuidanceIntent(activityKey: key)) {
                    Text("경로 안내")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color("Neutral800"))
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            } else {
                if state.subwayBoarded || state.busPhase == .moving ||
                   state.busPhase == .nearingStop {
                    if let locationCheckedAt = state.locationCheckedAt {
                        Text(locationCheckedAt.formatted(.dateTime.hour().minute()) + " 위치")
                    } else {
                        Text("위치 대기 중")
                    }
                } else {
                    Text((state.subwayArrivalCheckedAt ?? state.checkedAt)
                        .formatted(.dateTime.hour().minute()) + " 조회")
                }
                if state.completedSubwaySegmentIndex != nil, state.busJourney == nil {
                    Button(intent: RefreshJourneyIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("현재 위치에서 다음 버스 경로 확인")
                } else if state.busJourney != nil, state.busPhase == nil || state.busPhase == .approaching {
                    Button(intent: RefreshBusArrivalsIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("버스 도착 정보 새로고침")
                    if let route = singleBusRoute {
                        busBoardButton(route, index: -1)
                    }
                } else if state.awaitingSubwayTransfer,
                   (state.routeDisplay?.line5Index ?? -1) >
                    (state.routeDisplay?.line2Index ?? Int.max) {
                    Button(intent: RefreshSubwayArrivalsIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("열차 도착 정보 새로고침")
                    Button(intent: BoardLine5Intent(activityKey: key)) {
                        Text("5호선 탑승")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                } else if state.awaitingSubwayTransfer ||
                   (state.busPhase == .atStop && !state.subwayBoarded &&
                    state.subwayJourney != nil &&
                    state.routeDisplay?.firstBusNextStep == "2호선") {
                    Button(intent: RefreshSubwayArrivalsIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("열차 도착 정보 새로고침")
                    Button(intent: BoardRecommendedSubwayIntent(activityKey: key)) {
                        Text("2호선 탑승")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                } else if state.busPhase == .atStop, !state.subwayBoarded,
                          state.line5Journey != nil,
                          state.routeDisplay?.firstBusNextStep == "5호선" {
                    Button(intent: BoardLine5Intent(activityKey: key)) {
                        Text("5호선 탑승")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                } else if state.busJourney == nil, !state.subwayBoarded,
                          firstSubwayJourney?.lineName == "5호선" {
                    Button(intent: RefreshSubwayArrivalsIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("열차 도착 정보 새로고침")
                    Button(intent: BoardLine5Intent(activityKey: key)) {
                        Text("5호선 탑승")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                } else if state.busJourney == nil, !state.subwayBoarded,
                          firstSubwayJourney?.lineName == "2호선" {
                    Button(intent: RefreshSubwayArrivalsIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("열차 도착 정보 새로고침")
                    Button(intent: BoardRecommendedSubwayIntent(activityKey: key)) {
                        Text("2호선 탑승")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                } else if state.busPhase == nil || state.busPhase == .approaching ||
                          state.busPhase == .atStop,
                          !state.subwayBoarded {
                    Button(intent: RefreshJourneyIntent(activityKey: key)) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17)).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("경로 다시 확인")
                }
                if let boardedAt = state.manuallyBoardedAt,
                   Date.now.timeIntervalSince(boardedAt) < 120,
                   !state.subwayBoarded, state.busPhase != .atStop {
                    Button(intent: UndoBusBoardingIntent(activityKey: key)) {
                        Text("탑승 취소")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color("Neutral800"))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Color("Neutral300"))
    }
}

private struct JourneyRouteTrack: View {
    let display: JourneyRouteDisplay
    let progress: CGFloat

    var body: some View {
        GeometryReader { geometry in
                let width = geometry.size.width
                let passed = width * min(1, max(0, progress))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color("Neutral400")).frame(height: 8)
                    HStack(spacing: 0) {
                        ForEach(Array(display.segments.enumerated()), id: \.offset) { _, segment in
                            RoundedRectangle(cornerRadius: 999)
                                .fill(segment.mode == .walking ? Color.clear : segmentColor(segment.mode))
                                .frame(width: width * CGFloat(segment.distanceMeters) /
                                    CGFloat(max(1, display.totalMeters)), height: 8)
                        }
                    }
                    Capsule().fill(Color("Neutral700"))
                        .frame(width: max(0, passed), height: 8)
                    ForEach(Array(display.segments.enumerated()), id: \.offset) { index, segment in
                        let start = display.fraction(at: index, progress: 0)
                        let end = display.fraction(at: index, progress: 1)
                        if segment.mode != .walking && Double(progress) <= start + 0.001 {
                            let ordinal = display.segments.prefix(index).filter { $0.mode != .walking }.count
                            let iconX = min(max(CGFloat(10 + ordinal * 20),
                                                width * start + 10), width - 10)
                            let markerX = min(max(10, passed), width - 10)
                            if abs(iconX - markerX) >= 20 {
                                routeIcon(for: segment.mode)
                                    .position(x: iconX, y: 10)
                            }
                        }
                    }
                    Image("RouteMarker")
                        .resizable()
                        .frame(width: 20, height: 20)
                        .clipShape(Circle())
                        .position(x: min(max(10, passed), width - 10), y: 10)
                }.frame(height: 20)
        }
    }

    @ViewBuilder private func routeIcon(for mode: JourneyRouteMode) -> some View {
        switch mode {
        case .localBus, .metropolitanBus:
            Image(systemName: "bus.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(segmentColor(mode))
                .frame(width: 20, height: 20)
                .background(Color("Neutral10"), in: RoundedRectangle(cornerRadius: 5))
        case .subway2, .subway5:
            Text(mode == .subway2 ? "2" : "5")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(segmentColor(mode))
                .frame(width: 20, height: 20)
                .background(Color("Neutral10"), in: RoundedRectangle(cornerRadius: 5))
        case .otherSubway:
            Image(systemName: "tram.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(segmentColor(mode))
                .frame(width: 20, height: 20)
                .background(Color("Neutral10"), in: RoundedRectangle(cornerRadius: 5))
        case .walking:
            EmptyView()
        }
    }

    private func segmentColor(_ mode: JourneyRouteMode) -> Color {
        switch mode {
        case .walking: Color("Neutral400")
        case .localBus: Color(red: 48.0/255.0, green: 69.0/255.0, blue: 131.0/255.0)
        case .metropolitanBus: Color(red: 230.0/255.0, green: 0, blue: 18.0/255.0)
        case .subway2: Color(red: 0, green: 162.0/255.0, blue: 63.0/255.0)
        case .subway5: Color(red: 0.60, green: 0.39, blue: 0.70)
        case .otherSubway: Color("Neutral300")
        }
    }
}
