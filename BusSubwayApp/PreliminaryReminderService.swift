import ActivityKit
import CoreLocation
import EventKit
import Foundation
import UserNotifications

private struct CalendarReminderRecord: Codable {
    let eventID: String
    let arrivalDate: Date
    let selectedPlaceQuery: String
    let placeName: String
    let latitude: Double
    let longitude: Double
    let minutesBefore: Int
    let marginMinutes: Int
    let routeSeconds: Int?
    let originLatitude: Double?
    let originLongitude: Double?

    var place: CalendarPlaceCandidate {
        CalendarPlaceCandidate(name: placeName, address: "",
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
    }
}

struct CalendarReminderSyncResult {
    var updated = 0
    var cancelled = 0
    var needsPlaceReview = 0
    var failed = 0

    var message: String? {
        guard updated + cancelled + needsPlaceReview + failed > 0 else { return nil }
        var parts: [String] = []
        if updated > 0 { parts.append("변경된 일정 \(updated)건의 예비 안내를 다시 예약했습니다.") }
        if cancelled > 0 { parts.append("삭제되거나 지난 일정 \(cancelled)건의 예비 안내를 취소했습니다.") }
        if needsPlaceReview > 0 { parts.append("장소가 바뀐 일정 \(needsPlaceReview)건은 안내를 취소했습니다. 장소를 확인하고 다시 예약해 주세요.") }
        if failed > 0 { parts.append("일정 \(failed)건은 안내 변경에 실패했습니다. 기존 예약을 유지하며 다음에 다시 시도합니다.") }
        return parts.joined(separator: " ")
    }
}

enum PreliminaryReminderError: LocalizedError {
    case timePassed
    case liveActivitiesDisabled
    case unsupportedOS
    case noRoutes
    case sameOriginAndDestination
    case noActiveReminder

    var errorDescription: String? {
        switch self {
        case .timePassed: "권장 출발 전 알림 시각이 이미 지났습니다. 간격을 줄여 주세요."
        case .liveActivitiesDisabled: "설정에서 BUSSUB의 Live Activity를 허용해 주세요."
        case .unsupportedOS: "예약 Live Activity는 iOS 26 이상에서 사용할 수 있습니다."
        case .noRoutes: "출발지에서 목적지까지 계획 경로를 찾지 못했습니다."
        case .sameOriginAndDestination: "출발지와 목적지가 같습니다. 출발 위치를 확인해 주세요."
        case .noActiveReminder: "다시 표시할 일정 안내가 없습니다."
        }
    }
}

final class PreliminaryReminderService {
    private static let recordsKey = "bussub.calendarReminderRecords"

    var mostRecentlyScheduledEventID: String? {
        Self.records().last?.eventID
    }

    func savedSettings(for eventID: String) -> (minutesBefore: Int, marginMinutes: Int)? {
        guard let record = Self.records().first(where: { $0.eventID == eventID }) else { return nil }
        return (record.minutesBefore, record.marginMinutes)
    }

    func savedPlace(for eventID: String) -> (place: CalendarPlaceCandidate, query: String)? {
        guard let record = Self.records().first(where: { $0.eventID == eventID }) else { return nil }
        return (record.place, record.selectedPlaceQuery)
    }

    private static func records() -> [CalendarReminderRecord] {
        guard let data = UserDefaults.standard.data(forKey: recordsKey),
              let records = try? JSONDecoder().decode([CalendarReminderRecord].self, from: data) else { return [] }
        return records
    }

    private static func saveRecords(_ records: [CalendarReminderRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: recordsKey)
    }

    func schedule(event: CalendarEventOption, place: CalendarPlaceCandidate,
                  selectedPlaceQuery: String, minutesBefore: Int, marginMinutes: Int) async throws -> Date {
        let locationManager = await LocationPermissionManager()
        let currentLocation = try await locationManager.currentLocation()
        let origin = currentLocation.coordinate
        guard CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: place.coordinate.latitude,
                                       longitude: place.coordinate.longitude)) > 50 else {
            throw PreliminaryReminderError.sameOriginAndDestination
        }
        let routes = try await KakaoTransitService().routes(from: origin, to: place.coordinate)
        guard let routeSeconds = routes.map(\.totalTime).min() else {
            throw PreliminaryReminderError.noRoutes
        }
        let latestDeparture = event.arrivalDate.addingTimeInterval(
            -TimeInterval(routeSeconds + marginMinutes * 60))
        let start = latestDeparture.addingTimeInterval(TimeInterval(-minutesBefore * 60))
        guard start > .now else { throw PreliminaryReminderError.timePassed }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw PreliminaryReminderError.liveActivitiesDisabled
        }
        guard #available(iOS 26.0, *) else { throw PreliminaryReminderError.unsupportedOS }

        let attributes = JourneyActivityAttributes(
            destinationName: place.name,
            destinationLatitude: place.coordinate.latitude,
            destinationLongitude: place.coordinate.longitude,
            arrivalTarget: event.arrivalDate,
            marginMinutes: marginMinutes,
            calendarEventID: event.id,
            preliminaryStart: start
        )
        let state = JourneyActivityAttributes.ContentState(
            summary: "", expectedArrival: event.arrivalDate, latestDeparture: latestDeparture,
            meetsTarget: false, firstTransportConfirmed: false, kakaoRank: 0,
            selectedSeats: nil, reason: "", alternative: nil, checkedAt: .now,
            awaitingLocation: true
        )
        let alert = AlertConfiguration(title: "이동 안내 준비",
                                       body: "현재 위치 확인을 눌러 경로를 확인해 주세요.", sound: .default)
        let activity = try Activity<JourneyActivityAttributes>.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil, style: .standard, alertConfiguration: alert, start: start
        )
        for old in Activity<JourneyActivityAttributes>.activities where
            old.id != activity.id && old.attributes.calendarEventID == event.id {
            await old.end(nil, dismissalPolicy: .immediate)
        }
        var records = Self.records().filter { $0.eventID != event.id }
        records.append(CalendarReminderRecord(eventID: event.id, arrivalDate: event.arrivalDate,
            selectedPlaceQuery: selectedPlaceQuery, placeName: place.name,
            latitude: place.coordinate.latitude, longitude: place.coordinate.longitude,
            minutesBefore: minutesBefore, marginMinutes: marginMinutes,
            routeSeconds: routeSeconds, originLatitude: origin.latitude,
            originLongitude: origin.longitude))
        Self.saveRecords(records)
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: ["bussub.preliminary.\(event.id)"]
        )
        return start
    }

    func cancel(event: CalendarEventOption) async {
        await cancel(eventID: event.id)
    }

    func cancelAll() async {
        let eventIDs = Self.records().map(\.eventID)
        for eventID in eventIDs {
            await cancel(eventID: eventID)
        }
        UserDefaults.standard.removeObject(forKey: Self.recordsKey)
        print("BUSSUB calendar reminders cleared: \(eventIDs.count)")
    }

    private func cancel(eventID: String) async {
        for activity in Activity<JourneyActivityAttributes>.activities where activity.attributes.calendarEventID == eventID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        Self.saveRecords(Self.records().filter { $0.eventID != eventID })
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: ["bussub.preliminary.\(eventID)"]
        )
    }

    func synchronize() async throws -> CalendarReminderSyncResult {
        let records = Self.records()
        guard !records.isEmpty else { return CalendarReminderSyncResult() }
        let store = EKEventStore()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw CalendarEventError.accessDenied
        }
        var result = CalendarReminderSyncResult()
        for record in records {
            guard let event = store.event(withIdentifier: record.eventID), !event.isAllDay,
                  event.startDate > .now else {
                await cancel(eventID: record.eventID)
                result.cancelled += 1
                continue
            }
            let current = CalendarEventOption(id: record.eventID, title: event.title ?? "제목 없는 일정",
                startDate: event.startDate,
                location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            guard current.placeQueries.contains(record.selectedPlaceQuery) else {
                await cancel(eventID: record.eventID)
                result.needsPlaceReview += 1
                continue
            }
            guard current.arrivalDate != record.arrivalDate || record.routeSeconds == nil ||
                record.originLatitude == nil || record.originLongitude == nil else { continue }
            if let routeSeconds = record.routeSeconds,
               current.arrivalDate.addingTimeInterval(
                -TimeInterval(routeSeconds + record.marginMinutes * 60 + record.minutesBefore * 60)) <= .now {
                await cancel(eventID: record.eventID)
                result.cancelled += 1
                continue
            }
            do {
                _ = try await schedule(event: current, place: record.place,
                    selectedPlaceQuery: record.selectedPlaceQuery,
                    minutesBefore: record.minutesBefore, marginMinutes: record.marginMinutes)
                result.updated += 1
            } catch {
                result.failed += 1
            }
        }
        return result
    }

    func scheduledDate(for event: CalendarEventOption) -> Date? {
        guard #available(iOS 26.0, *) else { return nil }
        return Activity<JourneyActivityAttributes>.activities.first {
            $0.attributes.calendarEventID == event.id &&
                ($0.activityState == .pending || $0.activityState == .active)
        }?.attributes.preliminaryStart
    }

    func canRestore(event: CalendarEventOption) -> Bool {
        guard let record = Self.records().first(where: { $0.eventID == event.id }),
              let routeSeconds = record.routeSeconds else { return false }
        let start = record.arrivalDate.addingTimeInterval(
            -TimeInterval(routeSeconds + record.marginMinutes * 60 + record.minutesBefore * 60))
        return start <= .now && event.arrivalDate > .now
    }

    func restore(event: CalendarEventOption) async throws {
        guard let record = Self.records().first(where: { $0.eventID == event.id }),
              let routeSeconds = record.routeSeconds,
              canRestore(event: event) else { throw PreliminaryReminderError.noActiveReminder }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw PreliminaryReminderError.liveActivitiesDisabled
        }
        let latestDeparture = event.arrivalDate.addingTimeInterval(
            -TimeInterval(routeSeconds + record.marginMinutes * 60))
        let attributes = JourneyActivityAttributes(
            destinationName: record.placeName,
            destinationLatitude: record.latitude,
            destinationLongitude: record.longitude,
            arrivalTarget: event.arrivalDate,
            marginMinutes: record.marginMinutes,
            calendarEventID: event.id,
            preliminaryStart: .now
        )
        let state = JourneyActivityAttributes.ContentState(
            summary: "", expectedArrival: event.arrivalDate, latestDeparture: latestDeparture,
            meetsTarget: false, firstTransportConfirmed: false, kakaoRank: 0,
            selectedSeats: nil, reason: "", alternative: nil, checkedAt: .now,
            awaitingLocation: true
        )
        let activity = try Activity<JourneyActivityAttributes>.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
        for old in Activity<JourneyActivityAttributes>.activities where
            old.id != activity.id && old.attributes.calendarEventID == event.id {
            await old.end(nil, dismissalPolicy: .immediate)
        }
    }
}
