import ActivityKit
import AppIntents
import CoreLocation
import Foundation

struct RefreshBusArrivalsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "버스 도착 정보 새로고침"
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            let prior = activity.content.state
            guard !prior.subwayBoarded, prior.busPhase == nil || prior.busPhase == .approaching,
                  let bus = prior.busJourney else { continue }
            let names = Set(prior.busArrivals?.map(\.routeName) ??
                String(prior.summary.split(separator: "·").first ?? "")
                    .split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) })
            var refreshed: [JourneyBusArrivalOption] = []
            var failed = false
            let baseTravelSeconds = max(0, prior.busArrivals?.first.map {
                $0.expectedDestinationArrival.timeIntervalSince(prior.checkedAt) -
                    Double($0.minutesUntilArrival * 60)
            } ?? prior.expectedArrival.timeIntervalSince(prior.checkedAt))
            for name in names where !name.isEmpty {
                do {
                    let coordinate = bus.points.first.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    }
                    guard let arrival = try await BusArrivalService().arrival(
                        route: name, stopName: bus.boardingStop,
                        stopCoordinate: coordinate) else {
                        failed = true
                        continue
                    }
                    for (minutes, seats) in [
                        (arrival.firstMinutes, arrival.firstSeats),
                        (arrival.secondMinutes, arrival.secondSeats)
                    ] {
                        guard let minutes, minutes >= 0 else { continue }
                        refreshed.append(JourneyBusArrivalOption(routeName: name,
                            minutesUntilArrival: minutes,
                            seats: seats.flatMap { $0 >= 0 ? $0 : nil },
                            expectedDestinationArrival: Date.now.addingTimeInterval(
                                Double(minutes * 60) + baseTravelSeconds)))
                    }
                } catch {
                    failed = true
                    #if DEBUG
                    print("BUSSUB bus refresh failed: \(name) · \(error.localizedDescription)")
                    #endif
                }
            }
            var state = activity.content.state
            guard state.checkedAt == prior.checkedAt else { continue }
            if !failed {
                state.busArrivals = Array(refreshed.sorted {
                    $0.minutesUntilArrival < $1.minutesUntilArrival
                }.prefix(2))
                state.checkedAt = .now
                state.statusMessage = nil
            } else {
                state.statusMessage = "버스 도착 정보 조회 실패"
            }
            await activity.update(ActivityContent(state: state,
                staleDate: .now.addingTimeInterval(300)))
        }
        return .result()
    }
}

struct RefreshJourneyIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "현재 위치로 경로 다시 검색"
    static var description = IntentDescription("최신 위치와 교통정보로 경로를 다시 계산합니다.")

    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "선택 경로") var requestedKind: String?

    init() { activityKey = ""; requestedKind = nil }
    init(activityKey: String) { self.activityKey = activityKey; requestedKind = nil }
    init(activityKey: String, routeKind: JourneyRouteKind) {
        self.activityKey = activityKey
        requestedKind = routeKind.rawValue
    }

    func perform() async throws -> some IntentResult {
        var matchedActivity = false
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            matchedActivity = true
            #if DEBUG
            if activityKey == "bussub.preview.journey" {
                var state = activity.content.state
                state.awaitingLocation = false
                state.previewPhase = .beforeBoarding
                state.checkedAt = .now
                state.statusMessage = nil
                await activity.update(ActivityContent(state: state, staleDate: nil))
                continue
            }
            #endif
            var previous = activity.content.state
            previous.statusMessage = "현재 위치와 경로 확인 중…"
            await activity.update(ActivityContent(state: previous, staleDate: nil))

            if previous.subwayBoarded,
               let journey = previous.onLine5 ? previous.line5Journey : previous.subwayJourney {
                do {
                    let location = try await CurrentLocationProbe().fetch()
                    if let index = await SubwayJourneyRefresh.stationIndex(near: location, in: journey) {
                        await SubwayJourneyRefresh.update(activity, stationIndex: index,
                            locationAccuracy: Int(location.horizontalAccuracy.rounded()))
                    } else {
                        var state = activity.content.state
                        state.checkedAt = .now
                        state.locationCheckedAt = location.timestamp
                        state.locationAccuracyMeters = Int(location.horizontalAccuracy.rounded())
                        state.needsStationSelection = true
                        state.stationCandidateStart = max(0, (state.selectedStationIndex ?? 0) - 1)
                        state.statusMessage = "현재 역을 확인할 수 없습니다 · 역을 선택해 주세요"
                        await activity.update(ActivityContent(state: state, staleDate: nil))
                    }
                } catch {
                    var state = activity.content.state
                    state.checkedAt = .now
                    state.needsStationSelection = true
                    state.stationCandidateStart = max(0, state.selectedStationIndex ?? 0)
                    state.statusMessage = "위치 확인 실패 · 현재 역을 선택해 주세요"
                    await activity.update(ActivityContent(state: state, staleDate: nil))
                }
                continue
            }

            do {
                let location = try await CurrentLocationProbe().fetch()
                let destination = CLLocationCoordinate2D(
                    latitude: activity.attributes.destinationLatitude,
                    longitude: activity.attributes.destinationLongitude
                )
                let routes = try await KakaoTransitService().routes(from: location.coordinate, to: destination)
                let availableKinds = Set(routes.compactMap(\.routeKind))
                #if DEBUG
                print("BUSSUB route kinds: \(availableKinds.map(\.rawValue).sorted().joined(separator: ", "))")
                #endif
                let desiredKind = requestedKind.flatMap(JourneyRouteKind.init(rawValue:)) ??
                    previous.requestedRouteKind ?? previous.selectedRouteKind
                let selectedRoutes = desiredKind.map { kind in
                    routes.filter { $0.routeKind == kind }
                } ?? routes
                guard !selectedRoutes.isEmpty else { throw JourneyRefreshError.noRoutes }
                let recommendations = await RouteRecommendationService().compare(
                    selectedRoutes,
                    origin: location.coordinate,
                    arrivalTarget: activity.attributes.arrivalTarget,
                    marginMinutes: activity.attributes.marginMinutes
                )
                guard let best = recommendations.first else {
                    throw JourneyRefreshError.noRoutes
                }
                let previousChoice = (previous.requestedRouteKind == nil ? previous.routeOptions : nil).flatMap { options -> JourneyRouteOption? in
                    guard let index = previous.selectedRouteIndex, options.indices.contains(index) else { return nil }
                    return options[index]
                }
                if let previousChoice, previous.selectedRouteIndex != 0,
                   !recommendations.contains(where: {
                       ($0.selectedFirstTransport ?? $0.route.firstTransport) == previousChoice.firstTransportName
                   }) {
                    previous.statusMessage = "선택한 경로를 이번 조회에서 확인하지 못했습니다 · 다시 확인해 주세요"
                    previous.routeEstimateAvailable = false
                    previous.showsComparison = false
                    await activity.update(ActivityContent(state: previous, staleDate: .now))
                    continue
                }
                let recommended = previousChoice.flatMap { choice in
                    recommendations.first {
                        ($0.selectedFirstTransport ?? $0.route.firstTransport) == choice.firstTransportName
                    }
                } ?? best
                var state = JourneyActivityAttributes.ContentState(
                    summary: recommended.summary,
                    expectedArrival: recommended.expectedArrival,
                    latestDeparture: recommended.latestDeparture,
                    meetsTarget: recommended.meetsTarget,
                    firstTransportConfirmed: recommended.boardingRank == 0,
                    kakaoRank: recommended.kakaoRank,
                    selectedSeats: recommended.selectedSeats,
                    reason: recommended.reason,
                    alternative: nil,
                    checkedAt: recommended.checkedAt,
                    showsReason: previous.showsReason,
                    statusMessage: nil,
                    locationCheckedAt: location.timestamp,
                    locationAccuracyMeters: Int(location.horizontalAccuracy.rounded()),
                    awaitingLocation: false,
                    showsDeparturePrompt: previous.awaitingLocation || previous.showsDeparturePrompt,
                    currentBusLeaveBy: recommended.currentBusLeaveBy,
                    departureGuidance: recommended.actionGuidance()
                )
                state.subwayJourney = recommended.route.subwayJourney
                state.line5Journey = recommended.route.line5Journey
                state.hasBusThenSubway = recommended.route.firstBus != nil && recommended.route.subwayJourney != nil
                state.busJourney = recommended.route.busJourney
                state.busArrivals = recommended.busArrivals
                state.routeDisplay = recommended.route.routeDisplay
                state.selectedRouteKind = recommended.route.routeKind
                if state.selectedRouteKind != .misaLine5,
                   availableKinds.contains(.misaLine5) {
                    state.alternativeRouteKind = .misaLine5
                } else if state.selectedRouteKind != .metropolitanLine2,
                          availableKinds.contains(.metropolitanLine2) {
                    state.alternativeRouteKind = .metropolitanLine2
                }
                state.requestedRouteKind = nil
                state.shortReason = recommended.shortReason
                state.routeOptions = nil
                state.selectedRouteIndex = nil
                state.showsComparison = false
                #if DEBUG
                if let bytes = try? JSONEncoder().encode(state).count {
                    print("BUSSUB journey state: \(bytes) bytes, \(state.busArrivals?.count ?? 0) bus arrivals, \(state.routeDisplay?.segments.count ?? 0) segments")
                    print("BUSSUB selected route: \(state.selectedRouteKind?.rawValue ?? "other") · \(state.routeDisplay?.segments.map { "\($0.label):\($0.distanceMeters)m" }.joined(separator: " → ") ?? "none")")
                }
                #endif
                await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
                if let subway = SubwayArrivalUpdate.firstBoardingJourney(state) {
                    await SubwayArrivalUpdate.refresh(activity, journey: subway)
                }
                if recommended.route.firstBus != nil,
                   let traffic = await RoadTrafficService().congestion(on: recommended.route) {
                    var latest = activity.content.state
                    guard latest.summary == recommended.summary,
                          latest.checkedAt == recommended.checkedAt else { continue }
                    latest.roadCongestionNote = traffic.message
                    latest.roadTrafficCheckedAt = traffic.checkedAt
                    latest.roadCongested = traffic.isCongested
                    if traffic.isCongested, !previous.awaitingLocation,
                       previous.busJourney?.alightingStop == recommended.route.busJourney?.alightingStop,
                       recommended.expectedArrival.timeIntervalSince(previous.expectedArrival) >= 60 {
                        latest.trafficDelayReason = "도로 정체로 지연 예상"
                    }
                    await activity.update(ActivityContent(state: latest,
                        staleDate: traffic.checkedAt.addingTimeInterval(300)))
                }
            } catch {
                previous.statusMessage = "경로 확인 실패 · \(error.localizedDescription)"
                previous.departureGuidance = "경로 확인 실패 · 다시 시도"
                previous.routeEstimateAvailable = false
                await activity.update(ActivityContent(state: previous, staleDate: nil))
            }
        }
        guard matchedActivity else { throw JourneyRefreshError.activityNotFound }
        return .result()
    }
}

struct PreviewJourneyIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "테스트 안내 전환"
    @Parameter(title: "안내 키") var activityKey: String
    @Parameter(title: "화면") var phase: String

    init() { activityKey = ""; phase = "" }
    init(activityKey: String, phase: String) {
        self.activityKey = activityKey
        self.phase = phase
    }

    func perform() async throws -> some IntentResult {
        guard activityKey == "bussub.preview.journey",
              let next = JourneyPreviewPhase(rawValue: phase) else { return .result() }
        for activity in Activity<JourneyActivityAttributes>.activities where
            activity.attributes.calendarEventID == activityKey {
            var state = activity.content.state
            state.previewPhase = next
            state.awaitingLocation = false
            state.checkedAt = .now
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        return .result()
    }
}

private enum JourneyRefreshError: LocalizedError {
    case noRoutes
    case activityNotFound

    var errorDescription: String? {
        switch self {
        case .noRoutes: "현재 위치에서 확인된 경로가 없습니다."
        case .activityNotFound: "이동 안내가 종료됐거나 연결되지 않았습니다. 앱에서 다시 열어 주세요."
        }
    }
}
