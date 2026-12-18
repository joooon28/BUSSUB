import ActivityKit
import CoreLocation
import Foundation

struct RoutineDayPlan: Codable, Identifiable, Hashable {
    var weekday: Int
    var enabled: Bool
    var destinationName: String
    var arrivalHour: Int
    var arrivalMinute: Int
    var destinationLatitude: Double? = nil
    var destinationLongitude: Double? = nil

    var id: Int { weekday }
}

struct RecurringRoutine: Codable {
    var weekdays: Set<Int> = [2, 3, 4, 5] // Calendar: Sunday = 1
    var arrivalHour = 12
    var arrivalMinute = 0
    var preparationMinutes = 30
    var marginMinutes = 10
    var originLatitude: Double?
    var originLongitude: Double?
    var originName: String?
    var days: [RoutineDayPlan] = Self.defaultDays

    static let defaultDays: [RoutineDayPlan] = [
        .init(weekday: 2, enabled: true, destinationName: "서강대 마태오관", arrivalHour: 12, arrivalMinute: 0),
        .init(weekday: 3, enabled: true, destinationName: "서강대 아담샬관", arrivalHour: 10, arrivalMinute: 30),
        .init(weekday: 4, enabled: true, destinationName: "서강대 마태오관", arrivalHour: 12, arrivalMinute: 0),
        .init(weekday: 5, enabled: true, destinationName: "서강대 아담샬관", arrivalHour: 10, arrivalMinute: 30)
    ]

    static let storageKey = "bussub.recurringRoutine"
    static let enabledKey = "bussub.recurringRoutineEnabled"
    static let draftKey = "bussub.recurringRoutineDraft"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case weekdays, arrivalHour, arrivalMinute, preparationMinutes, marginMinutes, days,
             originLatitude, originLongitude, originName
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        weekdays = try values.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? [2, 3, 4, 5]
        arrivalHour = try values.decodeIfPresent(Int.self, forKey: .arrivalHour) ?? 12
        arrivalMinute = try values.decodeIfPresent(Int.self, forKey: .arrivalMinute) ?? 0
        preparationMinutes = try values.decodeIfPresent(Int.self, forKey: .preparationMinutes) ?? 30
        marginMinutes = try values.decodeIfPresent(Int.self, forKey: .marginMinutes) ?? 10
        days = try values.decodeIfPresent([RoutineDayPlan].self, forKey: .days) ?? Self.defaultDays
        originLatitude = try values.decodeIfPresent(Double.self, forKey: .originLatitude)
        originLongitude = try values.decodeIfPresent(Double.self, forKey: .originLongitude)
        originName = try values.decodeIfPresent(String.self, forKey: .originName)
    }

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        if value.days.isEmpty { value.days = defaultDays }
        return value
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    static func loadDraft() -> Self {
        if let data = UserDefaults.standard.data(forKey: draftKey),
           let draft = try? JSONDecoder().decode(Self.self, from: data) {
            return draft
        }
        return emptyDraft()
    }

    static func emptyDraft() -> Self {
        var draft = Self()
        draft.days = []
        draft.originLatitude = nil
        draft.originLongitude = nil
        draft.originName = nil
        return draft
    }

    func saveDraft() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.draftKey)
    }

    var fixedOrigin: CLLocationCoordinate2D? {
        if let originLatitude, let originLongitude {
            return CLLocationCoordinate2D(latitude: originLatitude, longitude: originLongitude)
        }
        guard let latitude = Double(LocalSecrets.testOriginLatitude),
              let longitude = Double(LocalSecrets.testOriginLongitude) else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct RoutineScheduleResult {
    let departures: [Date]
    let preparationStarts: [Date]
    let routeMinutes: [Int]
    let arrivalTargets: [Date]
    let destinationNames: [String]
}

enum RecurringRoutineError: LocalizedError {
    case missingHome
    case noDays
    case invalidDestination
    case sameOriginAndDestination(String)
    case noRoutes
    case unsupportedOS
    case liveActivitiesDisabled
    case pushTokenUnavailable

    var errorDescription: String? {
        switch self {
        case .missingHome: "고정 집 좌표가 설정되지 않았습니다."
        case .noDays: "반복할 요일을 하나 이상 선택해 주세요."
        case .invalidDestination: "목적지를 찾지 못했습니다. 장소 이름과 도착 시각을 확인해 주세요."
        case .sameOriginAndDestination(let name): "고정 출발지와 ‘\(name)’ 목적지가 같은 위치입니다. 출발지나 해당 일정의 목적지를 수정해 주세요."
        case .noRoutes: "집에서 학교까지 계획 경로를 찾지 못했습니다."
        case .unsupportedOS: "예약 Live Activity는 iOS 26 이상에서 사용할 수 있습니다."
        case .liveActivitiesDisabled: "설정에서 BUSSUB의 Live Activity를 허용해 주세요."
        case .pushTokenUnavailable: "Live Activity 시작 토큰이 아직 준비되지 않았습니다. 잠시 후 다시 시도해 주세요."
        }
    }
}

final class RecurringRoutineService {
    private struct Destination {
        let name: String
        let coordinate: CLLocationCoordinate2D
        let hour: Int
        let minute: Int
    }
    private struct Occurrence {
        let arrival: Date
        let destination: Destination
        let routeSeconds: Int
        let departure: Date
        let preparation: Date
    }
    private static let mateo = Destination(name: "서강대 마태오관",
        coordinate: CLLocationCoordinate2D(latitude: 37.5526918940509, longitude: 126.939273414434), hour: 12, minute: 0)
    private static let adam = Destination(name: "서강대 아담샬관",
        coordinate: CLLocationCoordinate2D(latitude: 37.5499361284391, longitude: 126.941833179491), hour: 10, minute: 30)

    private func destinations(for routine: RecurringRoutine) async throws -> [Int: Destination] {
        var result: [Int: Destination] = [:]
        for day in routine.days where day.enabled {
            let name = day.destinationName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, (0...23).contains(day.arrivalHour), (0...59).contains(day.arrivalMinute) else {
                throw RecurringRoutineError.invalidDestination
            }
            let coordinate: CLLocationCoordinate2D
            if name == Self.mateo.name { coordinate = Self.mateo.coordinate }
            else if name == Self.adam.name { coordinate = Self.adam.coordinate }
            else if let latitude = day.destinationLatitude,
                    let longitude = day.destinationLongitude {
                coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            } else { throw RecurringRoutineError.invalidDestination }
            result[day.weekday] = Destination(name: name, coordinate: coordinate,
                hour: day.arrivalHour, minute: day.arrivalMinute)
        }
        guard !result.isEmpty else { throw RecurringRoutineError.noDays }
        return result
    }

    func schedule(_ routine: RecurringRoutine, now: Date = .now,
                  forceReplacePending: Bool = false) async throws -> RoutineScheduleResult {
        guard let origin = routine.fixedOrigin else {
            throw RecurringRoutineError.missingHome
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw RecurringRoutineError.liveActivitiesDisabled
        }
        guard #available(iOS 26.0, *) else { throw RecurringRoutineError.unsupportedOS }

        let destinations = try await destinations(for: routine)
        let durations = try await routeDurations(from: origin, destinations: destinations)
        let occurrences = upcomingOccurrences(for: routine, after: now,
            destinations: destinations, routeSeconds: durations)
        try Task.checkCancellation()
        var oldPending = Activity<JourneyActivityAttributes>.activities
            .filter { $0.attributes.routineOccurrenceID != nil && $0.activityState == .pending }
            .sorted { $0.attributes.arrivalTarget < $1.attributes.arrivalTarget }
        for occurrence in occurrences {
            try Task.checkCancellation()
            if !forceReplacePending, let matchingIndex = oldPending.firstIndex(where: {
                $0.attributes.arrivalTarget == occurrence.arrival
                    && $0.attributes.destinationName == occurrence.destination.name
                    && $0.attributes.destinationLatitude == occurrence.destination.coordinate.latitude
                    && $0.attributes.destinationLongitude == occurrence.destination.coordinate.longitude
                    && $0.attributes.preliminaryStart == occurrence.preparation
                    && $0.attributes.marginMinutes == routine.marginMinutes
            }) {
                oldPending.remove(at: matchingIndex)
                continue
            }
            _ = try request(occurrence, routine: routine, checkedAt: now)
            if !oldPending.isEmpty {
                let old = oldPending.removeFirst()
                if old.activityState == .pending { await old.end(nil, dismissalPolicy: .immediate) }
            }
        }
        for old in oldPending where old.activityState == .pending {
            await old.end(nil, dismissalPolicy: .immediate)
        }
        routine.save()
        UserDefaults.standard.set(true, forKey: RecurringRoutine.enabledKey)
        return RoutineScheduleResult(
            departures: occurrences.map(\.departure),
            preparationStarts: occurrences.map(\.preparation),
            routeMinutes: occurrences.map { Int(ceil(Double($0.routeSeconds) / 60)) },
            arrivalTargets: occurrences.map(\.arrival),
            destinationNames: occurrences.map { $0.destination.name }
        )
    }

    func cancel() async throws {
        for activity in Activity<JourneyActivityAttributes>.activities where activity.attributes.routineOccurrenceID != nil {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        UserDefaults.standard.set(false, forKey: RecurringRoutine.enabledKey)
    }

    func currentSchedule() -> RoutineScheduleResult? {
        guard #available(iOS 26.0, *) else { return nil }
        let pending = Activity<JourneyActivityAttributes>.activities
            .filter { $0.attributes.routineOccurrenceID != nil && $0.activityState == .pending
                && $0.attributes.preliminaryStart != nil }
            .sorted { ($0.attributes.preliminaryStart ?? .distantFuture) < ($1.attributes.preliminaryStart ?? .distantFuture) }
        guard !pending.isEmpty else { return nil }
        return RoutineScheduleResult(
            departures: pending.map { $0.content.state.latestDeparture },
            preparationStarts: pending.compactMap { $0.attributes.preliminaryStart },
            routeMinutes: pending.map { max(0, Int(ceil($0.attributes.arrivalTarget.timeIntervalSince($0.content.state.latestDeparture) / 60)) - $0.attributes.marginMinutes) },
            arrivalTargets: pending.map { $0.attributes.arrivalTarget },
            destinationNames: pending.map { $0.attributes.destinationName }
        )
    }

    func shouldReplenish(now: Date = .now) -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        guard UserDefaults.standard.bool(forKey: RecurringRoutine.enabledKey) else { return false }
        let pending = Activity<JourneyActivityAttributes>.activities.filter {
            $0.attributes.routineOccurrenceID != nil && $0.activityState == .pending
                && $0.attributes.arrivalTarget > now
        }
        return pending.count < 3
    }

    func needsReschedule() -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        guard UserDefaults.standard.bool(forKey: RecurringRoutine.enabledKey) else { return false }
        let pending = Activity<JourneyActivityAttributes>.activities.filter {
            $0.attributes.routineOccurrenceID != nil && $0.activityState == .pending
        }
        if pending.count > 3 || Set(pending.map { $0.attributes.arrivalTarget }).count != pending.count {
            return true
        }
        return pending.contains { activity in
            guard activity.attributes.routineOccurrenceID != nil,
                  activity.activityState == .pending else { return false }
            let arrival = activity.attributes.arrivalTarget
            let weekday = Calendar.current.component(.weekday, from: arrival)
            guard let day = RecurringRoutine.load().days.first(where: { $0.weekday == weekday && $0.enabled }) else { return true }
            return activity.attributes.destinationName != day.destinationName
                || Calendar.current.component(.hour, from: arrival) != day.arrivalHour
                || Calendar.current.component(.minute, from: arrival) != day.arrivalMinute
        }
    }

    func replenish(now: Date = .now) async throws -> RoutineScheduleResult? {
        guard #available(iOS 26.0, *) else { throw RecurringRoutineError.unsupportedOS }
        guard shouldReplenish(now: now) else { return currentSchedule() }
        let routine = RecurringRoutine.load()
        let pending = Activity<JourneyActivityAttributes>.activities.filter {
            $0.attributes.routineOccurrenceID != nil && $0.activityState == .pending
                && $0.attributes.arrivalTarget > now
        }
        guard let origin = routine.fixedOrigin else {
            throw RecurringRoutineError.missingHome
        }
        let destinations = try await destinations(for: routine)
        let durations = try await routeDurations(from: origin, destinations: destinations)
        let existingIDs = Set(pending.compactMap { $0.attributes.routineOccurrenceID })
        let occurrences = upcomingOccurrences(for: routine, after: now,
            destinations: destinations, routeSeconds: durations)
            .filter { !existingIDs.contains(Self.occurrenceID(for: $0.arrival)) }
            .prefix(max(0, 3 - pending.count))
        for occurrence in occurrences {
            try Task.checkCancellation()
            _ = try request(occurrence, routine: routine, checkedAt: now)
        }
        return currentSchedule()
    }

    private func routeDurations(from origin: CLLocationCoordinate2D,
                                destinations: [Int: Destination]) async throws -> [Int: Int] {
        let service = KakaoTransitService()
        var durations: [Int: Int] = [:]
        var cachedByDestination: [String: Int] = [:]
        for (weekday, destination) in destinations {
            if origin.latitude == destination.coordinate.latitude &&
                origin.longitude == destination.coordinate.longitude {
                throw RecurringRoutineError.sameOriginAndDestination(destination.name)
            }
            let seconds: Int
            if let cached = cachedByDestination[destination.name] {
                seconds = cached
            } else {
                let routes: [KakaoTransitRoute]
                do {
                    routes = try await service.routes(from: origin, to: destination.coordinate)
                } catch KakaoTransitError.status("EQUAL_POINTS") {
                    throw RecurringRoutineError.sameOriginAndDestination(destination.name)
                }
                guard let found = routes.map(\.totalTime).min() else { throw RecurringRoutineError.noRoutes }
                seconds = found
                cachedByDestination[destination.name] = found
            }
            durations[weekday] = seconds
        }
        return durations
    }

    private func upcomingOccurrences(for routine: RecurringRoutine, after now: Date,
                                     destinations: [Int: Destination],
                                     routeSeconds: [Int: Int]) -> [Occurrence] {
        let calendar = Calendar.current
        return (0..<21).compactMap { offset -> Occurrence? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let destination = destinations[calendar.component(.weekday, from: day)],
                  let seconds = routeSeconds[calendar.component(.weekday, from: day)],
                  let arrival = calendar.date(bySettingHour: destination.hour, minute: destination.minute,
                                              second: 0, of: day) else { return nil }
            let departure = arrival.addingTimeInterval(-Double(seconds + routine.marginMinutes * 60))
            let preparation = departure.addingTimeInterval(-Double(routine.preparationMinutes * 60))
            guard preparation > now else { return nil }
            return Occurrence(arrival: arrival, destination: destination, routeSeconds: seconds,
                              departure: departure, preparation: preparation)
        }.prefix(3).map { $0 }
    }

    private func request(_ occurrence: Occurrence, routine: RecurringRoutine,
                         checkedAt: Date) throws -> Activity<JourneyActivityAttributes> {
        guard #available(iOS 26.0, *) else { throw RecurringRoutineError.unsupportedOS }
        let attributes = JourneyActivityAttributes(
            destinationName: occurrence.destination.name,
            destinationLatitude: occurrence.destination.coordinate.latitude,
            destinationLongitude: occurrence.destination.coordinate.longitude,
            arrivalTarget: occurrence.arrival,
            marginMinutes: routine.marginMinutes,
            preliminaryStart: occurrence.preparation,
            routineOccurrenceID: Self.occurrenceID(for: occurrence.arrival)
        )
        let state = JourneyActivityAttributes.ContentState(
            summary: "", expectedArrival: occurrence.arrival, latestDeparture: occurrence.departure,
            meetsTarget: false, firstTransportConfirmed: false, kakaoRank: 0,
            selectedSeats: nil, reason: "", alternative: nil, checkedAt: checkedAt,
            awaitingLocation: true
        )
        let alert = AlertConfiguration(title: "나갈 준비를 시작하세요",
            body: "현재 위치를 확인해 출발 시각과 경로를 다시 계산해 주세요.", sound: .default)
        return try Activity<JourneyActivityAttributes>.request(
            attributes: attributes, content: ActivityContent(state: state, staleDate: nil),
            pushType: nil, style: .standard, alertConfiguration: alert, start: occurrence.preparation
        )
    }

    private static func occurrenceID(for date: Date) -> String {
        "routine.\(date.formatted(.iso8601))"
    }
}
