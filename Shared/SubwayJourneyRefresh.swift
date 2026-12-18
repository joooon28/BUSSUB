import ActivityKit
import AppIntents
import CoreLocation
import MapKit
import Foundation

enum SubwayArrivalUpdate {
    static func firstBoardingJourney(
        _ state: JourneyActivityAttributes.ContentState
    ) -> SubwayJourneyContext? {
        guard state.busJourney == nil || state.busPhase == .atStop else { return nil }
        if state.awaitingSubwayTransfer,
           let display = state.routeDisplay {
            if let line2 = display.line2Index, let line5 = display.line5Index {
                return line2 > line5 ? state.subwayJourney : state.line5Journey
            }
        }
        switch state.routeDisplay?.segments.first(where: {
            $0.mode == .subway2 || $0.mode == .subway5 || $0.mode == .otherSubway
        })?.mode {
        case .subway2: return state.subwayJourney
        case .subway5: return state.line5Journey
        default: return nil
        }
    }

    static func refresh(_ activity: Activity<JourneyActivityAttributes>,
                        journey: SubwayJourneyContext) async {
        let prior = activity.content.state
        let options: [SubwayArrivalOption]?
        do {
            options = try await SeoulSubwayArrivalService().arrivals(for: journey)
        } catch {
            #if DEBUG
            print("BUSSUB subway arrival lookup failed: \(type(of: error))")
            #endif
            options = nil
        }
        var state = activity.content.state
        guard state.checkedAt == prior.checkedAt,
              !state.subwayBoarded,
              state.line5Journey == journey || state.subwayJourney == journey else { return }
        state.subwayArrivals = options
        state.subwayArrivalCheckedAt = options == nil ? nil : .now
        state.checkedAt = .now
        await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
    }
}

struct RefreshSubwayArrivalsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "열차 도착 정보 새로고침"
    @Parameter(title: "안내 키") var activityKey: String

    init() { activityKey = "" }
    init(activityKey: String) { self.activityKey = activityKey }

    func perform() async throws -> some IntentResult {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            (activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual") == activityKey {
            guard let journey = SubwayArrivalUpdate.firstBoardingJourney(activity.content.state),
                  !activity.content.state.subwayBoarded else { continue }
            await SubwayArrivalUpdate.refresh(activity, journey: journey)
        }
        return .result()
    }
}

enum SubwayJourneyRefresh {
    static func stationIndex(near location: CLLocation,
                             in journey: SubwayJourneyContext,
                             startingAt: Int = 0) async -> Int? {
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= 250 else { return nil }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "\(journey.lineName) 지하철역"
        request.region = MKCoordinateRegion(
            center: location.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
        )
        func nearbyIndex(in items: [MKMapItem]) -> Int? {
            let nearest = items.compactMap { item -> (Int, CLLocationDistance)? in
                let name = SeoulLine2Stations.normalized(item.name ?? "")
                guard let index = journey.stations.indices.first(where: { index in
                    let station = journey.stations[index]
                    return name == station || name.hasPrefix(station + "역") ||
                        name.hasPrefix(station + " ")
                }), index >= startingAt else { return nil }
                let distance = location.distance(from: CLLocation(
                    latitude: item.placemark.coordinate.latitude,
                    longitude: item.placemark.coordinate.longitude
                ))
                return (index, distance)
            }.min { $0.1 < $1.1 }
            guard let nearest, nearest.1 <= 250,
                  nearest.1 + location.horizontalAccuracy <= 400 else { return nil }
            return nearest.0
        }
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        if let index = nearbyIndex(in: items) { return index }

        request.naturalLanguageQuery = "지하철역"
        let nearbyStations = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        if let index = nearbyIndex(in: nearbyStations) { return index }

        // A long underground gap may skip many stations; do not limit recovery to the next three.
        for station in journey.stations.dropFirst(max(0, startingAt)) {
            let specific = MKLocalSearch.Request()
            specific.naturalLanguageQuery = "\(station)역 \(journey.lineName)"
            specific.region = request.region
            let results = (try? await MKLocalSearch(request: specific).start().mapItems) ?? []
            if let index = nearbyIndex(in: results) { return index }
        }
        return nil
    }

    static func update(_ activity: Activity<JourneyActivityAttributes>,
                       stationIndex: Int, locationAccuracy: Int? = nil) async {
        guard let journey = activity.content.state.onLine5 ? activity.content.state.line5Journey :
                  activity.content.state.subwayJourney,
              journey.stations.indices.contains(stationIndex) else { return }
        var state = activity.content.state
        state.subwayBoarded = true
        state.selectedStationIndex = stationIndex
        state.needsStationSelection = false
        state.checkedAt = .now
        state.locationAccuracyMeters = locationAccuracy
        state.awaitingLocation = false
        state.routeOptions = nil
        state.selectedRouteIndex = nil
        state.showsComparison = false
        let station = journey.stations[stationIndex]
        let remainingStops = journey.stations.count - stationIndex - 1
        let intervals = max(1, journey.stations.count - 1)
        let plannedSeconds = journey.plannedTravelSeconds * remainingStops / intervals
        if state.onLine5 {
            state.summary = "5호선 · \(station)역 도착"
            state.shortReason = nil
            state.statusMessage = nil
            if remainingStops == 0 {
                state.subwayBoarded = false
                state.onLine5 = false
                state.completedSubwaySegmentIndex = state.routeDisplay?.line5Index
                let nextIsLine2 = state.routeDisplay?.line2Index.map { line2 in
                    line2 > (state.routeDisplay?.line5Index ?? line2)
                } == true
                state.awaitingSubwayTransfer = nextIsLine2
                let nextBus = nextBusSegment(after: state.completedSubwaySegmentIndex, in: state)
                if let nextBus { prepareNextBus(&state, index: nextBus.index, segment: nextBus.segment) }
                state.summary = nextIsLine2 ? "\(station)역 도착 · 2호선으로 환승" :
                    nextBus.map { "\(($0.segment.busRoutes ?? [$0.segment.label]).joined(separator: "/")) · 다음 버스" } ??
                    "\(station)역 하차 · 목적지로 이동"
            }
            await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
            if remainingStops == 0 {
                if state.awaitingSubwayTransfer, let next = state.subwayJourney {
                    await SubwayArrivalUpdate.refresh(activity, journey: next)
                } else if nextBusSegment(after: state.completedSubwaySegmentIndex, in: state) != nil {
                    _ = try? await RefreshBusArrivalsIntent(activityKey: activityKey(for: activity)).perform()
                } else {
                    await updateFinalWalk(activity, from: station, lineName: "5호선")
                }
            }
            return
        }
        if remainingStops == 0 {
            if let line2 = state.routeDisplay?.line2Index,
               let line5 = state.routeDisplay?.line5Index,
               line5 > line2, state.line5Journey != nil {
                state.subwayBoarded = false
                state.awaitingSubwayTransfer = true
                state.summary = "\(station)역 도착 · 5호선으로 환승"
                await activity.update(ActivityContent(state: state,
                    staleDate: .now.addingTimeInterval(300)))
                if let next = state.line5Journey {
                    await SubwayArrivalUpdate.refresh(activity, journey: next)
                }
                return
            }
            state.subwayBoarded = false
            state.completedSubwaySegmentIndex = state.routeDisplay?.line2Index
            if let nextBus = nextBusSegment(after: state.routeDisplay?.line2Index, in: state) {
                prepareNextBus(&state, index: nextBus.index, segment: nextBus.segment)
                state.summary = "\((nextBus.segment.busRoutes ?? [nextBus.segment.label]).joined(separator: "/")) · 다음 버스"
                await activity.update(ActivityContent(state: state, staleDate: nil))
                _ = try? await RefreshBusArrivalsIntent(activityKey: activityKey(for: activity)).perform()
                return
            }
            do {
                let origin = try await coordinate(for: station)
                let destination = CLLocationCoordinate2D(
                    latitude: activity.attributes.destinationLatitude,
                    longitude: activity.attributes.destinationLongitude
                )
                let walkingSeconds = try await KakaoWalkingService().duration(from: origin, to: destination)
                let arrival = Date.now.addingTimeInterval(Double(walkingSeconds))
                let deadline = activity.attributes.arrivalTarget.addingTimeInterval(
                    -Double(activity.attributes.marginMinutes * 60)
                )
                state.summary = "\(station)역 하차 · 목적지까지 도보 약 \(Int(ceil(Double(walkingSeconds) / 60)))분"
                state.reason = "선택한 \(station)역에서 목적지까지 도보 경로를 다시 확인했습니다. 지하철역 출구 이동 시간은 별도로 고려해 주세요."
                state.shortReason = "\(station)역 기준 도보 경로 확인"
                state.departureGuidance = "\(station)역에서 하차 · 목적지까지 도보"
                state.statusMessage = "\(station)역 선택 · 도보 경로 확인 완료"
                state.expectedArrival = arrival
                state.latestDeparture = deadline.addingTimeInterval(-Double(walkingSeconds))
                state.meetsTarget = arrival <= deadline
                state.firstTransportConfirmed = true
                state.selectedSeats = nil
                state.alternative = nil
                state.routeEstimateAvailable = true
                await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(60)))
            } catch {
                state.summary = "\(station)역 하차 · 도보 경로 미확인"
                state.reason = "역 위치 또는 도보 경로 조회에 실패했습니다. 잠시 후 다시 검색해 주세요."
                state.shortReason = "도보 경로 조회 실패"
                state.departureGuidance = "목적지까지 도보 경로 다시 검색"
                state.statusMessage = "\(station)역 선택 · 도보 조회 실패"
                state.routeEstimateAvailable = false
                state.firstTransportConfirmed = false
                state.meetsTarget = false
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
            return
        }
        let canCheckTransfer = journey.alightingStation == "잠실" && plannedSeconds <= 25 * 60

        guard canCheckTransfer else {
            state.summary = "\(journey.lineName) \(journey.direction) · \(journey.alightingStation)역까지 \(remainingStops)역"
            state.reason = "\(station)역 기준 · 남은 지하철 약 \(Int(ceil(Double(plannedSeconds) / 60)))분(계획). 환승 버스는 가까워지면 다시 확인해 주세요."
            state.shortReason = "남은 \(remainingStops)역 · 환승 버스는 접근 후 확인"
            state.departureGuidance = "\(journey.alightingStation)역 접근 시 다시 검색"
            state.statusMessage = "\(station)역 선택 · 환승 버스 미확인"
            state.firstTransportConfirmed = false
            state.meetsTarget = false
            state.selectedSeats = nil
            state.routeEstimateAvailable = false
            await activity.update(ActivityContent(state: state, staleDate: nil))
            return
        }

        do {
            let origin = try await coordinate(for: journey.alightingStation)
            let destination = CLLocationCoordinate2D(
                latitude: activity.attributes.destinationLatitude,
                longitude: activity.attributes.destinationLongitude
            )
            let candidates = try await KakaoTransitService().routes(from: origin, to: destination)
                .filter { route in
                    guard let bus = route.firstBus else { return false }
                    return bus.routes.contains(where: { $0 == "9302" || $0 == "9302-1" ||
                                                        $0 == "9303" || $0 == "9303-1" })
                }
            let ranked = await RouteRecommendationService().compare(
                candidates, origin: origin, arrivalTarget: activity.attributes.arrivalTarget,
                marginMinutes: activity.attributes.marginMinutes,
                arrivalOffsetSeconds: plannedSeconds + (remainingStops > 0 ? 120 : 0)
            )
            guard let best = ranked.first, best.boardingRank == 0 else {
                state.summary = "잠실역 환승 버스 미확인"
                state.reason = "\(station)역에서 잠실역까지 계획 약 \(Int(ceil(Double(plannedSeconds) / 60)))분. 현재 조회된 첫째·둘째 차 중 환승 시점에 탈 수 있는 9302·9303 계열 차가 없습니다."
                state.shortReason = "조회된 차는 환승 시점에 탑승 어려움"
                state.departureGuidance = "환승 버스 확인 필요"
                state.statusMessage = "조회 가능한 환승 차 없음"
                state.firstTransportConfirmed = false
                state.meetsTarget = false
                state.selectedSeats = nil
                state.routeEstimateAvailable = false
                await activity.update(ActivityContent(state: state, staleDate: nil))
                return
            }
            state.summary = best.summary
            state.reason = "\(station)역 기준 · \(best.reason)"
            state.shortReason = best.shortReason
            state.alternative = ranked.dropFirst().first {
                $0.boardingRank == 0 && $0.selectedFirstTransport != best.selectedFirstTransport
            }?.summary
            if let alternative = ranked.dropFirst().first(where: {
                $0.boardingRank == 0 && $0.selectedFirstTransport != best.selectedFirstTransport
            }) {
                let guidance = "잠실역 도착 후 승차 위치로 이동 · 도착 전 재검색"
                state.routeOptions = [JourneyRouteOption(best, guidance: guidance),
                                      JourneyRouteOption(alternative, guidance: guidance)]
                state.selectedRouteIndex = 0
            }
            state.expectedArrival = best.expectedArrival
            state.latestDeparture = best.latestDeparture
            state.meetsTarget = best.meetsTarget
            state.firstTransportConfirmed = true
            state.kakaoRank = best.kakaoRank
            state.selectedSeats = best.selectedSeats
            state.departureGuidance = remainingStops > 0
                ? "잠실역 도착 후 승차 위치로 이동 · 도착 전 재검색"
                : best.currentBusLeaveBy.map {
                    "현재 차 · \($0.formatted(.dateTime.hour().minute()))까지 승차 위치로 이동"
                } ?? "현재 차 승차 여유 확인"
            state.statusMessage = "\(station)역 기준 · 환승 후보(현재 조회)"
            state.routeEstimateAvailable = true
            await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(60)))
        } catch {
            state.summary = "잠실역 환승 정보 미확인"
            state.reason = "역 위치 또는 경로 조회에 실패했습니다. 네트워크를 확인하고 다시 검색해 주세요."
            state.shortReason = "환승 정보 조회 실패 · 다시 검색 필요"
            state.departureGuidance = "환승 경로 다시 검색"
            state.statusMessage = "환승 조회 실패"
            state.firstTransportConfirmed = false
            state.meetsTarget = false
            state.selectedSeats = nil
            state.routeEstimateAvailable = false
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    private static func nextBusSegment(after index: Int?,
                                       in state: JourneyActivityAttributes.ContentState) ->
        (index: Int, segment: JourneyRouteSegment)? {
        guard let index, let segments = state.routeDisplay?.segments else { return nil }
        guard let next = segments.indices.first(where: { $0 > index && segments[$0].mode != .walking }),
              segments[next].mode == .localBus || segments[next].mode == .metropolitanBus else { return nil }
        return (next, segments[next])
    }

    private static func prepareNextBus(_ state: inout JourneyActivityAttributes.ContentState,
                                       index: Int, segment: JourneyRouteSegment) {
        state.selectedRouteKind = nil
        state.busJourney = BusJourneyContext(boardingStop: segment.boardingStop ?? "승차 정류장",
            alightingStop: segment.alightingStop ?? "하차 정류장",
            plannedTravelSeconds: segment.plannedTravelSeconds,
            points: segment.busPoints ?? [])
        state.activeBusSegmentIndex = index
        state.busPhase = nil
        state.busProgress = nil
        state.busArrivals = nil
        state.manuallyBoardedBus = nil
        state.manuallyBoardedAt = nil
        state.departureGuidance = segment.boardingStop.map { "\($0)에서 \(segment.label) 탑승" }
        state.statusMessage = nil
        state.checkedAt = .now
    }

    private static func activityKey(for activity: Activity<JourneyActivityAttributes>) -> String {
        activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual"
    }

    private static func updateFinalWalk(_ activity: Activity<JourneyActivityAttributes>,
                                        from station: String, lineName: String) async {
        var state = activity.content.state
        do {
            let origin = try await coordinate(for: station, lineName: lineName)
            let destination = CLLocationCoordinate2D(latitude: activity.attributes.destinationLatitude,
                                                      longitude: activity.attributes.destinationLongitude)
            let seconds = try await KakaoWalkingService().duration(from: origin, to: destination)
            state.summary = "목적지까지 도보 약 \(Int(ceil(Double(seconds) / 60)))분"
            state.expectedArrival = .now.addingTimeInterval(Double(seconds))
            state.routeEstimateAvailable = true
        } catch {
            if let walk = state.routeDisplay?.segments.last(where: { $0.mode == .walking }) {
                let seconds = max(60, walk.plannedTravelSeconds ?? walk.distanceMeters * 60 / 75)
                state.summary = "목적지까지 도보 약 \(Int(ceil(Double(seconds) / 60)))분"
                state.expectedArrival = .now.addingTimeInterval(Double(seconds))
            } else {
                state.summary = "목적지까지 도보 경로 미확인"
            }
        }
        await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
    }

    private static func coordinate(for station: String, lineName: String = "2호선") async throws -> CLLocationCoordinate2D {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "\(station)역 \(lineName)"
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.55, longitude: 126.99),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
        let result = try await MKLocalSearch(request: request).start()
        guard let item = result.mapItems.first(where: {
            ($0.name ?? "").contains(station)
        }) else { throw KakaoTransitError.invalidResponse }
        return item.placemark.coordinate
    }
}
