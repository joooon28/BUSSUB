import ActivityKit
import CoreLocation
import Foundation
import UIKit

@MainActor
final class JourneyLocationTracker: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = JourneyLocationTracker()

    private let manager = CLLocationManager()
    private var lastProgress: [String: Double] = [:]
    private var lastRoute: [String: BusJourneyContext] = [:]
    private var movingSamples: [String: Int] = [:]
    private var lastUpdate: [String: Date] = [:]
    private var lastStationProbe: [String: Date] = [:]
    private var reconcileTask: Task<Void, Never>?
    private var backgroundSession: CLBackgroundActivitySession?
    #if DEBUG
    private var replayTask: Task<Void, Never>?
    private var replayBackgroundSession: CLBackgroundActivitySession?
    private var isReplayMode: Bool {
        ProcessInfo.processInfo.arguments.contains("--bussub-create-and-replay-route") ||
        ProcessInfo.processInfo.arguments.contains("--bussub-replay-real-route") ||
        ProcessInfo.processInfo.arguments.contains("--bussub-test-seongsu") ||
        ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--bussub-mock-seongsu-") })
    }
    #endif

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 35
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        guard reconcileTask == nil else { return }
        #if DEBUG
        if isReplayMode {
            startReplayLocationSession()
        }
        #endif
        reconcileTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.reconcile()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        #if DEBUG
        if let mockStage = ProcessInfo.processInfo.arguments.first(where: {
            $0.hasPrefix("--bussub-mock-seongsu-")
        }) {
            Task { await showSeongsuMock(stage: mockStage) }
        } else if ProcessInfo.processInfo.arguments.contains("--bussub-test-seongsu") {
            Task {
                await createRealRouteForReplay(destination: .seongsu)
                await replaySeongsuRoute()
            }
        } else if ProcessInfo.processInfo.arguments.contains("--bussub-create-and-replay-route") {
            Task {
                await createRealRouteForReplay(destination: .sogang)
                if ProcessInfo.processInfo.arguments.contains("--bussub-select-misa-line5") {
                    do {
                        _ = try await SwitchJourneyRouteIntent(
                            activityKey: "bussub.debug.actual-route", routeKind: .misaLine5).perform()
                        print("BUSSUB route selection: 5호선 경로 요청 완료")
                    } catch {
                        print("BUSSUB route selection failed: \(error.localizedDescription)")
                    }
                }
                replayCurrentRoute()
            }
        } else if ProcessInfo.processInfo.arguments.contains("--bussub-replay-real-route") {
            replayCurrentRoute()
        }
        #endif
    }

    func resumeIfNeeded() {
        reconcile()
    }

    private func reconcile() {
        #if DEBUG
        if isReplayMode { return }
        #endif
        // Start while the app is foregrounded, before a lock-screen intent changes the route or boarding state.
        let journeys = Activity<JourneyActivityAttributes>.activities.filter {
            ($0.activityState == .active || $0.activityState == .stale) &&
            $0.content.state.previewPhase == nil &&
            !$0.content.state.destinationArrived
        }
        guard !journeys.isEmpty,
              (manager.authorizationStatus == .authorizedWhenInUse ||
               manager.authorizationStatus == .authorizedAlways) else {
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            backgroundSession?.invalidate()
            backgroundSession = nil
            return
        }
        if !manager.allowsBackgroundLocationUpdates {
            guard UIApplication.shared.applicationState == .active else { return }
            backgroundSession = CLBackgroundActivitySession()
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        #if DEBUG
        if isReplayMode { startReplayLocationSession(); return }
        #endif
        reconcile()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        #if DEBUG
        if isReplayMode { return }
        #endif
        for location in locations {
            guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 250,
                  abs(location.timestamp.timeIntervalSinceNow) < 30 else { continue }
            Task { await updateActivities(at: location, simulated: false) }
        }
    }

    private func updateActivities(at location: CLLocation, simulated: Bool) async {
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            activity.content.state.previewPhase == nil &&
            !activity.content.state.destinationArrived &&
            activity.content.state.subwayBoarded {
            let state = activity.content.state
            guard let journey = state.onLine5 ? state.line5Journey : state.subwayJourney,
                  Date.now.timeIntervalSince(lastStationProbe[activity.id] ?? .distantPast) >= 30 else { continue }
            lastStationProbe[activity.id] = .now
            if let index = await SubwayJourneyRefresh.stationIndex(near: location, in: journey,
                    startingAt: state.selectedStationIndex ?? 0),
               index > (state.selectedStationIndex ?? 0) {
                lastUpdate[activity.id] = .now
                await SubwayJourneyRefresh.update(activity, stationIndex: index,
                    locationAccuracy: Int(location.horizontalAccuracy.rounded()))
            } else if Date.now.timeIntervalSince(lastUpdate[activity.id] ?? .distantPast) >= 90 {
                var current = activity.content.state
                current.locationCheckedAt = location.timestamp
                current.locationAccuracyMeters = Int(location.horizontalAccuracy.rounded())
                lastUpdate[activity.id] = .now
                await activity.update(ActivityContent(state: current,
                    staleDate: .now.addingTimeInterval(300)))
            }
        }
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            activity.content.state.previewPhase == nil &&
            !activity.content.state.destinationArrived &&
            !activity.content.state.subwayBoarded &&
            !activity.content.state.awaitingSubwayTransfer &&
            activity.content.state.completedSubwaySegmentIndex == nil {
            guard var state = Optional(activity.content.state),
                  let route = state.busJourney,
                  let match = route.match(location),
                  match.distance <= max(100, location.horizontalAccuracy * 2) else { continue }

            if lastRoute[activity.id] != route {
                lastRoute[activity.id] = route
                lastProgress[activity.id] = nil
                movingSamples[activity.id] = nil
            }

            let previous = lastProgress[activity.id] ?? state.busProgress ?? 0
            let progress = max(previous, match.progress)
            let progressed = progress - previous
            lastProgress[activity.id] = progress
            if progressed >= 0.015 && location.speed >= 4 {
                movingSamples[activity.id, default: 0] += 1
            }
            let phase: BusJourneyPhase
            if state.busPhase == .atStop ||
               (progress >= 0.95 && (state.busPhase == .moving || state.busPhase == .nearingStop ||
                                    movingSamples[activity.id, default: 0] >= 2)) {
                phase = .atStop
            } else if progress >= 0.80 && movingSamples[activity.id, default: 0] >= 2 {
                phase = .nearingStop
            } else if state.manuallyBoardedBus != nil || state.busPhase == .moving ||
                      movingSamples[activity.id, default: 0] >= 2 {
                phase = .moving
            } else {
                phase = .approaching
            }
            let phaseChanged = phase != state.busPhase
            guard phaseChanged || progressed >= 0.04 ||
                  Date.now.timeIntervalSince(lastUpdate[activity.id] ?? .distantPast) >= 90 else { continue }
            state.busProgress = progress
            state.busPhase = phase
            state.simulatedLocation = simulated
            state.locationCheckedAt = location.timestamp
            state.locationAccuracyMeters = Int(location.horizontalAccuracy.rounded())
            lastUpdate[activity.id] = .now
            await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
            if phase == .atStop,
               let subway = SubwayArrivalUpdate.firstBoardingJourney(state) {
                await SubwayArrivalUpdate.refresh(activity, journey: subway)
            }
            #if DEBUG
            if simulated {
                print("BUSSUB route replay: \(phase.rawValue) \(Int(progress * 100))%")
            }
            #endif
        }
        for activity in Activity<JourneyActivityAttributes>.activities where
            (activity.activityState == .active || activity.activityState == .stale) &&
            activity.content.state.previewPhase == nil &&
            !activity.content.state.destinationArrived {
            let state = activity.content.state
            guard isOnFinalLeg(state) else { continue }
            let destination = CLLocation(latitude: activity.attributes.destinationLatitude,
                longitude: activity.attributes.destinationLongitude)
            guard location.horizontalAccuracy <= 100,
                  location.distance(from: destination) + location.horizontalAccuracy <= 250 else { continue }
            var arrived = state
            arrived.destinationArrived = true
            arrived.expectedArrival = location.timestamp
            arrived.checkedAt = .now
            arrived.locationCheckedAt = location.timestamp
            arrived.routeEstimateAvailable = true
            arrived.statusMessage = nil
            await activity.update(ActivityContent(state: arrived, staleDate: nil))
            print("BUSSUB destination arrived: \(activity.attributes.destinationName)")
        }
    }

    private func isOnFinalLeg(_ state: JourneyActivityAttributes.ContentState) -> Bool {
        guard !state.awaitingSubwayTransfer else { return false }
        guard let display = state.routeDisplay,
              let lastTransitIndex = display.segments.lastIndex(where: { $0.mode != .walking }) else {
            return false
        }
        let lastTransit = display.segments[lastTransitIndex]
        switch lastTransit.mode {
        case .metropolitanBus, .localBus:
            return state.busPhase == .atStop &&
                (state.activeBusSegmentIndex ?? display.firstBusIndex) == lastTransitIndex
        case .subway2:
            return state.subwayBoarded && !state.onLine5 ||
                state.selectedStationIndex == state.subwayJourney.map { $0.stations.count - 1 }
        case .subway5:
            return state.subwayBoarded && state.onLine5 ||
                state.selectedStationIndex == state.line5Journey.map { $0.stations.count - 1 }
        default:
            return false
        }
    }

    #if DEBUG
    private func startReplayLocationSession() {
        guard manager.authorizationStatus == .authorizedWhenInUse ||
              manager.authorizationStatus == .authorizedAlways else { return }
        if replayBackgroundSession == nil {
            replayBackgroundSession = CLBackgroundActivitySession()
        }
        manager.pausesLocationUpdatesAutomatically = false
        manager.distanceFilter = kCLDistanceFilterNone
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }

    private enum ReplayDestination { case sogang, seongsu }

    private func showSeongsuMock(stage: String) async {
        let key = "bussub.debug.seongsu-mock"
        let now = Date.now
        let target = now.addingTimeInterval(stage == "--bussub-mock-seongsu-destination" ?
            15 * 60 : 75 * 60)
        let expected = now.addingTimeInterval(60 * 60)
        let busStop = "미사강변2차푸르지오.센트리버"
        let subway = SubwayJourneyContext(lineName: "2호선", direction: "외선",
            boardingStation: "잠실", alightingStation: "성수",
            stations: ["잠실", "잠실나루", "강변", "구의", "건대입구", "성수"],
            plannedTravelSeconds: 15 * 60)
        let route = JourneyRouteDisplay(segments: [
            .init(mode: .metropolitanBus, label: "9302", distanceMeters: 12_000,
                boardingStop: busStop, alightingStop: "잠실광역환승센터"),
            .init(mode: .walking, label: "도보", distanceMeters: 450,
                boardingStop: nil, alightingStop: nil),
            .init(mode: .subway2, label: "2호선", distanceMeters: 7_000,
                boardingStop: "잠실", alightingStop: "성수")
        ])
        var state = JourneyActivityAttributes.ContentState(
            summary: "9302 · 잠실역 환승 · 2호선 성수역 하차",
            expectedArrival: expected, latestDeparture: now.addingTimeInterval(5 * 60),
            meetsTarget: true, firstTransportConfirmed: true, kakaoRank: 0,
            selectedSeats: 12, reason: "Debug 목데이터", alternative: nil, checkedAt: now)
        state.routeDisplay = route
        state.subwayJourney = subway
        state.hasBusThenSubway = true
        state.busJourney = BusJourneyContext(boardingStop: busStop,
            alightingStop: "잠실광역환승센터", plannedTravelSeconds: 35 * 60, points: [])
        state.busArrivals = [
            JourneyBusArrivalOption(routeName: "9302", minutesUntilArrival: 4,
                seats: 12, expectedDestinationArrival: expected),
            JourneyBusArrivalOption(routeName: "9302", minutesUntilArrival: 14,
                seats: 21, expectedDestinationArrival: expected.addingTimeInterval(10 * 60))
        ]
        state.simulatedLocation = true
        state.roadCongestionNote = "도로 정체 징후 없음"
        state.roadTrafficCheckedAt = now
        state.roadCongested = false
        switch stage {
        case "--bussub-mock-seongsu-bus":
            state.busPhase = .moving
            state.busProgress = 0.45
        case "--bussub-mock-seongsu-transfer":
            state.busPhase = .atStop
            state.busProgress = 1
            state.subwayArrivals = [SubwayArrivalOption(destination: "성수",
                secondsUntilArrival: 180, receivedAt: now)]
            state.subwayArrivalCheckedAt = now
        case "--bussub-mock-seongsu-subway":
            state.subwayBoarded = true
            state.selectedStationIndex = 3
            state.busPhase = .atStop
            state.busProgress = 1
        case "--bussub-mock-seongsu-arrival":
            state.subwayBoarded = true
            state.selectedStationIndex = subway.stations.count - 1
            state.busPhase = .atStop
            state.busProgress = 1
        case "--bussub-mock-seongsu-destination":
            state.subwayBoarded = true
            state.selectedStationIndex = subway.stations.count - 1
            state.busPhase = .atStop
            state.busProgress = 1
            state.destinationArrived = true
            state.expectedArrival = now
        default: break
        }
        let attributes = JourneyActivityAttributes(destinationName: "성수역 · 화면 목데이터",
            destinationLatitude: 37.54444, destinationLongitude: 127.05611,
            arrivalTarget: target, marginMinutes: 10, calendarEventID: key)
        for existing in Activity<JourneyActivityAttributes>.activities where
            existing.attributes.calendarEventID == key {
            await existing.end(nil, dismissalPolicy: .immediate)
        }
        do {
            _ = try Activity<JourneyActivityAttributes>.request(attributes: attributes,
                content: ActivityContent(state: state, staleDate: now.addingTimeInterval(300)),
                pushType: nil)
            print("BUSSUB Seongsu mock displayed: \(stage)")
            if ProcessInfo.processInfo.arguments.contains("--bussub-check-live-apis") {
                for attempt in 1...2 {
                    do {
                        let bus = try await GyeonggiBusService().arrival(route: "9302", stopName: busStop)
                        print("BUSSUB live API bus attempt \(attempt): first=\(bus?.firstMinutes.map(String.init) ?? "nil") second=\(bus?.secondMinutes.map(String.init) ?? "nil")")
                    } catch {
                        print("BUSSUB live API bus attempt \(attempt) failed: \(error.localizedDescription)")
                    }
                    if stage == "--bussub-mock-seongsu-before-bus" {
                        let previousCheck = Activity<JourneyActivityAttributes>.activities.first {
                            $0.attributes.calendarEventID == key
                        }?.content.state.checkedAt
                        _ = try? await RefreshBusArrivalsIntent(activityKey: key).perform()
                        try? await Task.sleep(for: .seconds(1))
                        let refreshed = Activity<JourneyActivityAttributes>.activities.first {
                            $0.attributes.calendarEventID == key
                        }?.content.state
                        print("BUSSUB live bus refresh attempt \(attempt): count=\(refreshed?.busArrivals?.count ?? -1), updated=\(refreshed?.checkedAt != previousCheck), status=\(refreshed?.statusMessage ?? "ok")")
                    }
                    do {
                        let trains = try await SeoulSubwayArrivalService().arrivals(for: subway)
                        print("BUSSUB live API subway attempt \(attempt): count=\(trains.count), destinations=\(trains.map(\.destination).joined(separator: ","))")
                    } catch {
                        print("BUSSUB live API subway attempt \(attempt) failed: \(error.localizedDescription)")
                    }
                    _ = try? await RefreshSubwayArrivalsIntent(activityKey: key).perform()
                    try? await Task.sleep(for: .seconds(1))
                    let refreshed = Activity<JourneyActivityAttributes>.activities.first {
                        $0.attributes.calendarEventID == key
                    }?.content.state
                    print("BUSSUB live refresh attempt \(attempt): count=\(refreshed?.subwayArrivals?.count ?? -1), checked=\(refreshed?.subwayArrivalCheckedAt == nil ? "nil" : "present")")
                }
            }
        } catch {
            print("BUSSUB Seongsu mock failed: \(error.localizedDescription)")
        }
    }

    private func createRealRouteForReplay(destination: ReplayDestination) async {
        let seongsu = destination == .seongsu
        let key = seongsu ? "bussub.debug.seongsu-route" : "bussub.debug.actual-route"
        for activity in Activity<JourneyActivityAttributes>.activities where
            activity.attributes.calendarEventID == key {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let target = Date.now.addingTimeInterval(3 * 60 * 60)
        let attributes = JourneyActivityAttributes(
            destinationName: seongsu ? "성수역 · 실제 경로 검증" : "서강대 마태오관 · 실제 경로 검증",
            destinationLatitude: seongsu ? 37.5446 : 37.5526918940509,
            destinationLongitude: seongsu ? 127.0557 : 126.939273414434,
            arrivalTarget: target, marginMinutes: 10, calendarEventID: key)
        let state = JourneyActivityAttributes.ContentState(
            summary: "", expectedArrival: target,
            latestDeparture: .now, meetsTarget: false,
            firstTransportConfirmed: false, kakaoRank: 0,
            selectedSeats: nil, reason: "", alternative: nil,
            checkedAt: .now, awaitingLocation: true)
        do {
            _ = try Activity<JourneyActivityAttributes>.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil)
            _ = try await RefreshJourneyIntent(activityKey: key).perform()
            let ready = Activity<JourneyActivityAttributes>.activities.first {
                $0.attributes.calendarEventID == key
            }
            print("BUSSUB real route setup: \(ready?.content.state.routeDisplay?.segments.map(\.label).joined(separator: " → ") ?? "no route")")
        } catch {
            print("BUSSUB real route setup failed: \(error.localizedDescription)")
        }
    }

    private func replaySeongsuRoute() async {
        let key = "bussub.debug.seongsu-route"
        guard let activity = Activity<JourneyActivityAttributes>.activities.first(where: {
            $0.attributes.calendarEventID == key
        }) else { return }
        var state = activity.content.state
        guard let display = state.routeDisplay else {
            print("BUSSUB Seongsu replay: route lookup failed: \(state.statusMessage ?? "unknown")")
            return
        }
        state.showsDeparturePrompt = false
        await activity.update(ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)))
        print("BUSSUB Seongsu replay: \(display.segments.map(\.label).joined(separator: " → "))")
        for segment in display.segments where segment.mode == .subway2 || segment.mode == .subway5 {
            guard let journey = segment.mode == .subway2 ? activity.content.state.subwayJourney :
                activity.content.state.line5Journey else { continue }
            if segment.mode == .subway2 {
                _ = try? await BoardRecommendedSubwayIntent(activityKey: key).perform()
            } else {
                _ = try? await BoardLine5Intent(activityKey: key).perform()
            }
            print("BUSSUB Seongsu replay: boarded \(journey.lineName), \(journey.stations.count) stations")
            for index in journey.stations.indices.dropFirst() {
                try? await Task.sleep(for: .seconds(3))
                let coordinates: [String: CLLocationCoordinate2D] = [
                    "구의": .init(latitude: 37.53717, longitude: 127.08622),
                    "건대입구": .init(latitude: 37.54044, longitude: 127.07086),
                    "성수": .init(latitude: 37.54444, longitude: 127.05611)
                ]
                guard let coordinate = coordinates[journey.stations[index]] else {
                    print("BUSSUB Seongsu replay: coordinate unavailable for \(journey.stations[index])")
                    continue
                }
                let location = CLLocation(coordinate: coordinate,
                    altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 10,
                    course: 0, speed: 12, timestamp: .now)
                lastUpdate[activity.id] = nil
                await updateActivities(at: location, simulated: true)
                print("BUSSUB Seongsu replay: \(journey.stations[index]) expected=\(index) actual=\(activity.content.state.selectedStationIndex ?? -1)")
            }
        }
    }

    private func replayCurrentRoute() {
        guard replayTask == nil else { return }
        replayTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(8))
            guard let activity = Activity<JourneyActivityAttributes>.activities.first(where: {
                ($0.activityState == .active || $0.activityState == .stale) &&
                $0.content.state.previewPhase == nil &&
                !$0.content.state.subwayBoarded &&
                $0.content.state.busJourney != nil
            }), let route = activity.content.state.busJourney else {
                print("BUSSUB route replay: no active real journey with bus coordinates")
                manager.stopUpdatingLocation()
                manager.allowsBackgroundLocationUpdates = false
                replayBackgroundSession?.invalidate()
                replayBackgroundSession = nil
                return
            }
            lastProgress[activity.id] = nil
            movingSamples[activity.id] = nil
            lastUpdate[activity.id] = nil
            var reset = activity.content.state
            reset.busProgress = nil
            reset.busPhase = nil
            reset.simulatedLocation = true
            await activity.update(ActivityContent(state: reset, staleDate: .now.addingTimeInterval(300)))
            print("BUSSUB route replay: \(route.points.count) coordinates for \(route.alightingStop)")
            for point in route.points {
                guard !Task.isCancelled else { break }
                let location = CLLocation(coordinate: CLLocationCoordinate2D(
                    latitude: point.latitude, longitude: point.longitude),
                    altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 10,
                    course: 0, speed: 12, timestamp: .now)
                await updateActivities(at: location, simulated: true)
                try? await Task.sleep(for: .seconds(3))
            }
            print("BUSSUB route replay: finished")
            if ProcessInfo.processInfo.arguments.contains("--bussub-replay-line5") {
                await replayLine5Transfer(activity)
            }
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            replayBackgroundSession?.invalidate()
            replayBackgroundSession = nil
        }
    }

    private func replayLine5Transfer(_ activity: Activity<JourneyActivityAttributes>) async {
        let key = activity.attributes.routineOccurrenceID ?? activity.attributes.calendarEventID ?? "manual"
        guard activity.content.state.busPhase == .atStop,
              let line5 = activity.content.state.line5Journey,
              activity.content.state.subwayJourney != nil else {
            print("BUSSUB line5 replay: prerequisites missing")
            return
        }
        do {
            _ = try await BoardLine5Intent(activityKey: key).perform()
        } catch {
            print("BUSSUB line5 replay: boarding failed \(error.localizedDescription)")
            return
        }
        print("BUSSUB line5 replay: boarded=\(activity.content.state.onLine5), stops=\(line5.stations.count)")
        try? await Task.sleep(for: .seconds(5))
        for index in line5.stations.indices.dropFirst() {
            guard !Task.isCancelled else { return }
            await SubwayJourneyRefresh.update(activity, stationIndex: index, locationAccuracy: 10)
            let state = activity.content.state
            print("BUSSUB line5 replay: \(line5.stations[index]), index=\(state.selectedStationIndex ?? -1), transfer=\(state.awaitingSubwayTransfer)")
            try? await Task.sleep(for: .seconds(3))
        }
        guard activity.content.state.awaitingSubwayTransfer else {
            print("BUSSUB line5 replay: transfer state missing")
            return
        }
        try? await Task.sleep(for: .seconds(5))
        do {
            _ = try await BoardRecommendedSubwayIntent(activityKey: key).perform()
            let state = activity.content.state
            print("BUSSUB line5 replay: line2 boarded=\(state.subwayBoarded && !state.onLine5), station=\(state.selectedStationIndex ?? -1)")
        } catch {
            print("BUSSUB line5 replay: line2 boarding failed \(error.localizedDescription)")
        }
    }
    #endif
}
