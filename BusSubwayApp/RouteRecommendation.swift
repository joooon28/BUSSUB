import CoreLocation
import Foundation

struct RouteRecommendation {
    let route: KakaoTransitRoute
    let kakaoRank: Int
    let expectedArrival: Date
    let effectiveDuration: Int
    let latestDeparture: Date
    let currentBusLeaveBy: Date?
    let meetsTarget: Bool
    let boardingRank: Int
    let seatRank: Int
    let selectedSeats: Int?
    let selectedFirstTransport: String?
    let outdoorWaitMinutes: Int?
    let busArrivals: [JourneyBusArrivalOption]
    var reason: String
    let shortReason: String
    let checkedAt: Date

    var summary: String {
        "\(selectedFirstTransport ?? route.firstTransport) · 약 \(Int(ceil(Double(effectiveDuration) / 60)))분 · 환승 \(route.transferCount)회"
    }

    func actionGuidance(now: Date = .now) -> String {
        if boardingRank == 0, let currentBusLeaveBy {
            if currentBusLeaveBy <= now { return "지금 출발 · 현재 차 승차 여유 확인" }
            return "\(currentBusLeaveBy.formatted(.dateTime.hour().minute()))까지 출발 · 현재 차 기준"
        }
        if latestDeparture <= now { return "지금 출발 판단 필요 · 교통편 재검색" }
        return "계획상 \(latestDeparture.formatted(.dateTime.hour().minute()))까지 출발 · 출발 전 재검색"
    }
}

struct RouteRecommendationService {
    func compare(
        _ routes: [KakaoTransitRoute],
        origin: CLLocationCoordinate2D,
        arrivalTarget: Date,
        marginMinutes: Int,
        now: Date = .now,
        arrivalOffsetSeconds: Int = 0
    ) async -> [RouteRecommendation] {
        let deadline = arrivalTarget.addingTimeInterval(-Double(marginMinutes * 60))
        let busService = BusArrivalService()
        let walkingService = KakaoWalkingService()
        var recommendations: [RouteRecommendation] = []
        var arrivalCache: [String: GyeonggiBusArrival] = [:]
        var walkingCache: [String: Int] = [:]
        var failedWalkingStops: Set<String> = []

        for (index, route) in routes.prefix(12).enumerated() {
            var boardingRank = 1 // 실시간 첫 교통편 확인 불가
            var seatRank = 1 // 좌석 수 미제공
            var selectedSeats: Int?
            var busReason = "첫 교통편 실시간 도착은 확인되지 않았습니다."
            var shortReason = "첫 교통편 도착정보 미확인"
            var effectiveDuration = route.totalTime
            var selectedFirstTransport: String?
            var currentBusLeaveBy: Date?
            var outdoorWaitMinutes: Int?
            var busArrivals: [JourneyBusArrivalOption] = []

            if let firstBus = route.firstBus {
                #if DEBUG
                print("BUSSUB first bus query: \(firstBus.routes.joined(separator: ",")) at \(firstBus.stop)")
                #endif
                selectedFirstTransport = firstBus.routes.joined(separator: "/")
                var walkSeconds: Int?
                if let stop = firstBus.stopCoordinate {
                    let key = "\(stop.latitude)|\(stop.longitude)"
                    if let cached = walkingCache[key] {
                        walkSeconds = cached
                    } else if !failedWalkingStops.contains(key) {
                        if let seconds = try? await walkingService.duration(from: origin, to: stop) {
                            walkingCache[key] = seconds
                            walkSeconds = seconds
                        } else {
                            failedWalkingStops.insert(key)
                        }
                    }
                }
                if walkSeconds == nil, firstBus.walkSeconds > 0 {
                    walkSeconds = firstBus.walkSeconds
                }
                let walkMinutes = walkSeconds.map { Int(ceil(Double($0) / 60)) }
                let offsetMinutes = Int(ceil(Double(max(0, arrivalOffsetSeconds)) / 60))
                var reachable: [(route: String, minutes: Int, isSecond: Bool, seats: Int?)] = []
                var reported: [(route: String, minutes: Int, seats: Int?)] = []
                var missedFirstMinutes: Int?
                for routeName in firstBus.routes {
                    let cacheKey = "\(routeName)|\(firstBus.stop)"
                    let arrival: GyeonggiBusArrival?
                    if let cached = arrivalCache[cacheKey] {
                        arrival = cached
                    } else {
                        do {
                            arrival = try await busService.arrival(route: routeName,
                                stopName: firstBus.stop, stopCoordinate: firstBus.stopCoordinate)
                        } catch {
                            #if DEBUG
                            print("BUSSUB bus arrival error: \(routeName) · \(error.localizedDescription)")
                            #endif
                            arrival = nil
                        }
                        if let arrival { arrivalCache[cacheKey] = arrival }
                    }
                    #if DEBUG
                    if let arrival {
                        print("BUSSUB bus arrival: \(routeName) first=\(arrival.firstMinutes.map(String.init) ?? "nil") second=\(arrival.secondMinutes.map(String.init) ?? "nil")")
                    } else {
                        print("BUSSUB bus arrival: \(routeName) no matching stop or response")
                    }
                    #endif
                    guard let arrival else { continue }
                    if let minutes = arrival.firstMinutes {
                        reported.append((routeName, minutes, arrival.firstSeats.flatMap { $0 >= 0 ? $0 : nil }))
                        if let walkSeconds,
                           BusBoardingWindow.canBoard(etaMinutes: minutes, walkingSeconds: walkSeconds,
                                                      arrivalOffsetSeconds: arrivalOffsetSeconds) {
                            reachable.append((routeName, minutes, false, arrival.firstSeats.flatMap { $0 >= 0 ? $0 : nil }))
                        } else if walkSeconds != nil {
                            missedFirstMinutes = min(missedFirstMinutes ?? minutes, minutes)
                        }
                    }
                    if let minutes = arrival.secondMinutes, let walkSeconds,
                       BusBoardingWindow.canBoard(etaMinutes: minutes, walkingSeconds: walkSeconds,
                                                  arrivalOffsetSeconds: arrivalOffsetSeconds) {
                        reachable.append((routeName, minutes, true, arrival.secondSeats.flatMap { $0 >= 0 ? $0 : nil }))
                    }
                    if let minutes = arrival.secondMinutes {
                        reported.append((routeName, minutes, arrival.secondSeats.flatMap { $0 >= 0 ? $0 : nil }))
                    }
                }
                let seatAvailable = reachable.filter { $0.seats != 0 }
                var selectedBusMinutes: Int?
                if let best = seatAvailable.min(by: { $0.minutes < $1.minutes }) ?? reachable.min(by: { $0.minutes < $1.minutes }) {
                    selectedBusMinutes = best.minutes
                    boardingRank = best.seats == 0 ? 2 : 0
                    selectedSeats = best.seats
                    seatRank = best.seats.map { $0 < 10 ? 2 : 0 } ?? 1
                    selectedFirstTransport = best.route
                    if best.seats != 0, let walkSeconds {
                        outdoorWaitMinutes = max(0, Int(ceil(Double(
                            best.minutes * 60 - arrivalOffsetSeconds - walkSeconds
                        ) / 60)))
                    }
                    if best.seats != 0, let walkMinutes, arrivalOffsetSeconds == 0 {
                        currentBusLeaveBy = now.addingTimeInterval(Double((best.minutes - walkMinutes - 2) * 60))
                    }
                    // Kakao totalTime can already include waiting. Replacing its first wait
                    // with GBIS ETA must not add that wait to totalTime a second time.
                    let explicitStepSeconds = route.steps.reduce(0) { $0 + $1.properties.time }
                    effectiveDuration = max(arrivalOffsetSeconds + route.totalTime,
                                            best.minutes * 60 + max(0, explicitStepSeconds - firstBus.walkSeconds))
                    let seatEvidence: String
                    if let seats = best.seats {
                        seatEvidence = seats < 10 ? " · 잔여 \(seats)석(여유 적음)" : " · 잔여 \(seats)석"
                    } else {
                        seatEvidence = " · 좌석정보 없음"
                    }
                    let offsetReason = offsetMinutes > 0 ? " · 환승역까지 계획 약 \(offsetMinutes)분" : ""
                    busReason = "GBIS \(best.route)번 \(best.isSecond ? "두 번째 차 " : "")\(best.minutes)분 후\(offsetReason) · 승차 위치까지 도보 \(walkMinutes ?? 0)분 · 승차 여유 2분\(seatEvidence)"
                    shortReason = "\(best.route) \(best.isSecond ? "두 번째 차 · " : "")\(best.minutes)분 후 · 도보 \(walkMinutes ?? 0)분\(best.seats.map { " · \($0)석" } ?? " · 좌석 미확인")"
                } else if let missedFirstMinutes, let walkMinutes {
                    boardingRank = 2
                    busReason = "첫 버스 \(missedFirstMinutes)분 후 · 환승역까지 계획 \(offsetMinutes)분, 정류장 도보 \(walkMinutes)분과 승차 여유 2분이 필요합니다. 다음 버스 정보 없음."
                    shortReason = "첫 차 \(missedFirstMinutes)분 후 · 도보·환승 후 탑승 어려움"
                } else if walkMinutes == nil {
                    busReason = "승차 정류장 도보 경로를 확인하지 못해 첫 버스 탑승 가능 여부를 판단할 수 없습니다."
                    shortReason = "승차 위치까지 도보시간 미확인"
                } else {
                    busReason = "첫 버스(\(firstBus.routes.joined(separator: ", ")))의 실시간 도착을 확인하지 못했습니다."
                    shortReason = "\(firstBus.routes.joined(separator: "/")) 도착정보 미확인"
                }
                let candidates: [(route: String, minutes: Int, seats: Int?)] = reachable.isEmpty
                    ? reported : reachable.map { ($0.route, $0.minutes, $0.seats) }
                let sortedCandidates = candidates.filter { $0.minutes >= 0 }
                    .sorted { $0.minutes < $1.minutes }
                let anchorMinutes = selectedBusMinutes ?? sortedCandidates.first?.minutes ?? 0
                busArrivals = sortedCandidates.prefix(2).map { candidate in
                    JourneyBusArrivalOption(
                        routeName: candidate.route,
                        minutesUntilArrival: candidate.minutes,
                        seats: candidate.seats,
                        expectedDestinationArrival: now.addingTimeInterval(Double(
                            effectiveDuration + (candidate.minutes - anchorMinutes) * 60)))
                }
            } else if route.steps.contains(where: { $0.properties.type == "SUBWAY" }) {
                busReason = "첫 교통편은 지하철입니다. 실시간 열차 도착은 아직 반영하지 않았습니다."
                shortReason = "지하철 열차 도착정보 미반영"
            }

            if arrivalOffsetSeconds > 0, boardingRank != 0 {
                effectiveDuration = max(effectiveDuration, arrivalOffsetSeconds + route.totalTime)
            }
            let expectedArrival = now.addingTimeInterval(Double(effectiveDuration))
            let latestDeparture = deadline.addingTimeInterval(-Double(effectiveDuration))
            let meetsTarget = expectedArrival <= deadline && boardingRank != 2
            let slackMinutes = Int(floor(arrivalTarget.timeIntervalSince(expectedArrival) / 60))
            let timing = slackMinutes >= 10 ? "도착 여유 \(slackMinutes)분" :
                slackMinutes >= 0 ? "도착 여유 \(slackMinutes)분 · 목표 여유 10분 미만" :
                "약 \(-slackMinutes)분 지각 예상"
            let reason = "\(timing) · \(busReason)"
            recommendations.append(.init(route: route, kakaoRank: index + 1, expectedArrival: expectedArrival,
                                         effectiveDuration: effectiveDuration,
                                         latestDeparture: latestDeparture, currentBusLeaveBy: currentBusLeaveBy,
                                         meetsTarget: meetsTarget,
                                         boardingRank: boardingRank, seatRank: seatRank,
                                         selectedSeats: selectedSeats, selectedFirstTransport: selectedFirstTransport,
                                         outdoorWaitMinutes: outdoorWaitMinutes, busArrivals: busArrivals,
                                         reason: reason, shortReason: shortReason, checkedAt: now))
        }
        let hasTenMinuteMargin = recommendations.contains {
            $0.boardingRank != 2 && $0.expectedArrival <= arrivalTarget.addingTimeInterval(-600)
        }
        var sorted = recommendations.sorted {
            if hasTenMinuteMargin {
                let lhsEligible = $0.boardingRank != 2 &&
                    $0.expectedArrival <= arrivalTarget.addingTimeInterval(-600)
                let rhsEligible = $1.boardingRank != 2 &&
                    $1.expectedArrival <= arrivalTarget.addingTimeInterval(-600)
                if lhsEligible != rhsEligible { return lhsEligible }
                if lhsEligible {
                    if let lhsWait = $0.outdoorWaitMinutes, let rhsWait = $1.outdoorWaitMinutes,
                       lhsWait != rhsWait { return lhsWait < rhsWait }
                    if ($0.outdoorWaitMinutes != nil) != ($1.outdoorWaitMinutes != nil) {
                        return $0.outdoorWaitMinutes != nil
                    }
                }
            }
            if ($0.boardingRank == 2) != ($1.boardingRank == 2) { return $0.boardingRank != 2 }
            if $0.expectedArrival != $1.expectedArrival { return $0.expectedArrival < $1.expectedArrival }
            if $0.boardingRank != $1.boardingRank { return $0.boardingRank < $1.boardingRank }
            if $0.seatRank != $1.seatRank { return $0.seatRank < $1.seatRank }
            return $0.route.transferCount < $1.route.transferCount
        }
        if hasTenMinuteMargin, !sorted.isEmpty, let wait = sorted[0].outdoorWaitMinutes {
            sorted[0].reason = "도착 여유 10분 이상 · 야외 대기 약 \(wait)분. \(sorted[0].reason)"
        }
        if !sorted.isEmpty, let fastest = recommendations.min(by: { $0.route.totalTime < $1.route.totalTime }),
           sorted[0].kakaoRank != fastest.kakaoRank {
            let comparison: String
            if fastest.selectedSeats == 0 {
                comparison = "카카오 최단 후보는 현재 잔여 0석이라 우선순위를 낮췄습니다."
            } else if fastest.boardingRank == 2 {
                comparison = "카카오 최단 후보는 정류장까지 걸어가면 확인된 첫 차를 놓칠 수 있습니다."
            } else if fastest.seatRank > sorted[0].seatRank, let seats = fastest.selectedSeats {
                comparison = "카카오 최단 후보는 잔여 \(seats)석으로 좌석 여유가 더 적습니다."
            } else if fastest.boardingRank == 1, sorted[0].boardingRank == 0 {
                comparison = "카카오 최단 후보의 첫 교통편 실시간 도착은 확인되지 않았습니다."
            } else if sorted[0].expectedArrival < fastest.expectedArrival {
                let difference = Int(ceil(fastest.expectedArrival.timeIntervalSince(sorted[0].expectedArrival) / 60))
                comparison = "GBIS 첫 차 도착을 반영하면 카카오 최단 후보보다 약 \(difference)분 일찍 도착합니다."
            } else if let selectedWait = sorted[0].outdoorWaitMinutes,
                      let fastestWait = fastest.outdoorWaitMinutes,
                      selectedWait < fastestWait {
                comparison = "도착 여유 10분 이상인 후보 중 야외 대기가 \(fastestWait - selectedWait)분 짧습니다."
            } else {
                comparison = "도착 여유와 확인된 첫 교통편을 함께 비교했습니다."
            }
            sorted[0].reason = "\(comparison) \(sorted[0].reason)"
        }
        return sorted
    }
}
