import Foundation

@main
struct SubwayJourneyContextCases {
    static func main() {
        let inner = SeoulLine2Stations.journey(from: "신촌", to: "잠실(송파구청)",
            guidance: "2호선 (신촌 > 잠실(송파구청))", nextStop: "이대", plannedTravelSeconds: 2100)
        precondition(inner?.direction == "내선")
        precondition(inner?.stations.first == "신촌")
        precondition(inner?.stations.last == "잠실")
        precondition(inner?.stations.contains("왕십리") == true)

        let outer = SeoulLine2Stations.journey(from: "잠실", to: "신촌",
            guidance: "2호선 (잠실 > 신촌)", nextStop: "잠실나루", plannedTravelSeconds: 2100)
        precondition(outer?.direction == "외선")
        precondition(outer?.stations.last == "신촌")

        let unknown = SeoulLine2Stations.journey(from: "신촌", to: "잠실",
            guidance: "2호선", nextStop: nil, plannedTravelSeconds: 2100)
        precondition(unknown == nil)
        print("Subway direction cases passed")
    }
}
