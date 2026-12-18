import Foundation

/// The rail leg selected by route search. Station names are ordered in travel direction.
struct SubwayJourneyContext: Codable, Hashable {
    let lineName: String
    let direction: String
    let boardingStation: String
    let alightingStation: String
    let stations: [String]
    let plannedTravelSeconds: Int

    var initialStationIndex: Int { 0 }

    func candidates(startingAt index: Int, count: Int = 4) -> ArraySlice<String> {
        guard !stations.isEmpty else { return [] }
        let start = min(max(0, index), max(0, stations.count - 1))
        return stations[start..<min(stations.count, start + count)]
    }
}

enum SeoulLine2Stations {
    // 서울 2호선 본선의 내선 방향. 지선은 포함하지 않는다.
    static let inner = [
        "시청", "을지로입구", "을지로3가", "을지로4가", "동대문역사문화공원",
        "신당", "상왕십리", "왕십리", "한양대", "뚝섬", "성수", "건대입구",
        "구의", "강변", "잠실나루", "잠실", "잠실새내", "종합운동장", "삼성",
        "선릉", "역삼", "강남", "교대", "서초", "방배", "사당", "낙성대",
        "서울대입구", "봉천", "신림", "신대방", "구로디지털단지", "대림",
        "신도림", "문래", "영등포구청", "당산", "합정", "홍대입구",
        "신촌", "이대", "아현", "충정로"
    ]

    static func journey(from rawBoarding: String, to rawAlighting: String,
                        guidance: String, nextStop rawNextStop: String? = nil,
                        plannedTravelSeconds: Int) -> SubwayJourneyContext? {
        let boarding = normalized(rawBoarding)
        let alighting = normalized(rawAlighting)
        guard boarding != alighting,
              let boardingIndex = inner.firstIndex(of: boarding),
              inner.contains(alighting) else { return nil }
        let ordered: [String]
        let direction: String
        let nextStop = rawNextStop.map(normalized)
        let followsInner = nextStop == inner[(boardingIndex + 1) % inner.count]
        let followsOuter = nextStop == inner[(boardingIndex - 1 + inner.count) % inner.count]
        if guidance.contains("내선") || (!guidance.contains("외선") && followsInner) {
            ordered = inner
            direction = "내선"
        } else if guidance.contains("외선") || followsOuter {
            ordered = [inner[0]] + inner.dropFirst().reversed()
            direction = "외선"
        } else {
            return nil
        }
        guard let orderedStart = ordered.firstIndex(of: boarding),
              let orderedEnd = ordered.firstIndex(of: alighting) else { return nil }
        let length = orderedEnd >= orderedStart
            ? orderedEnd - orderedStart + 1
            : ordered.count - orderedStart + orderedEnd + 1
        guard length > 1, length <= ordered.count else { return nil }
        let stations = (0..<length).map { ordered[(orderedStart + $0) % ordered.count] }
        return SubwayJourneyContext(lineName: "2호선", direction: direction,
                                    boardingStation: boarding, alightingStation: alighting,
                                    stations: stations, plannedTravelSeconds: plannedTravelSeconds)
    }

    static func normalized(_ name: String) -> String {
        var result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parenthesis = result.firstIndex(of: "(") {
            result = String(result[..<parenthesis])
        }
        if result.hasSuffix("역") { result.removeLast() }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum SeoulLine5Stations {
    // 미사에서 왕십리 방향으로 이어지는 본선. 다른 지선은 API의 정차역 목록을 우선 사용한다.
    static let towardCity = [
        "미사", "강일", "상일동", "고덕", "명일", "굽은다리", "길동", "강동",
        "천호", "광나루", "아차산", "군자", "장한평", "답십리", "마장", "왕십리",
        "행당", "신금호", "청구", "동대문역사문화공원", "을지로4가", "종로3가",
        "광화문", "서대문", "충정로", "애오개", "공덕", "마포", "여의나루", "여의도"
    ]

    static func journey(from rawBoarding: String, to rawAlighting: String,
                        apiStops: [String], plannedTravelSeconds: Int) -> SubwayJourneyContext? {
        let boarding = SeoulLine2Stations.normalized(rawBoarding)
        let alighting = SeoulLine2Stations.normalized(rawAlighting)
        guard boarding != alighting else { return nil }
        let reported = apiStops.map(SeoulLine2Stations.normalized)
        let stations: [String]
        if reported.count > 2, reported.first == boarding, reported.last == alighting {
            stations = reported
        } else if let start = towardCity.firstIndex(of: boarding),
                  let end = towardCity.firstIndex(of: alighting) {
            stations = start <= end ? Array(towardCity[start...end]) :
                Array(towardCity[end...start].reversed())
        } else {
            stations = [boarding, alighting]
        }
        return SubwayJourneyContext(lineName: "5호선", direction: "\(alighting) 방면",
                                    boardingStation: boarding, alightingStation: alighting,
                                    stations: stations, plannedTravelSeconds: plannedTravelSeconds)
    }
}
