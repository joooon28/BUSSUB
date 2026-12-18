import CoreLocation
import Foundation

struct BusJourneyPoint: Codable, Hashable {
    let latitude: Double
    let longitude: Double

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

enum BusJourneyPhase: String, Codable, Hashable {
    case approaching, moving, nearingStop, atStop
}

struct BusJourneyContext: Codable, Hashable {
    let boardingStop: String
    let alightingStop: String
    let plannedTravelSeconds: Int?
    let points: [BusJourneyPoint]

    func match(_ location: CLLocation) -> (progress: Double, distance: CLLocationDistance)? {
        guard points.count >= 2 else { return nil }
        var total = 0.0
        var lengths: [Double] = []
        for index in 1..<points.count {
            let length = points[index - 1].location.distance(from: points[index].location)
            lengths.append(length)
            total += length
        }
        guard total > 0 else { return nil }
        var bestDistance = Double.infinity
        var bestProgress = 0.0
        var traversed = 0.0
        for index in lengths.indices {
            let start = points[index].location
            let end = points[index + 1].location
            let latitudeScale = 111_000.0
            let longitudeScale = latitudeScale * cos(location.coordinate.latitude * .pi / 180)
            let dx = (end.coordinate.longitude - start.coordinate.longitude) * longitudeScale
            let dy = (end.coordinate.latitude - start.coordinate.latitude) * latitudeScale
            let px = (location.coordinate.longitude - start.coordinate.longitude) * longitudeScale
            let py = (location.coordinate.latitude - start.coordinate.latitude) * latitudeScale
            let fraction = min(1, max(0, (px * dx + py * dy) / max(1, dx * dx + dy * dy)))
            let distance = hypot(px - fraction * dx, py - fraction * dy)
            if distance < bestDistance {
                bestDistance = distance
                bestProgress = (traversed + fraction * lengths[index]) / total
            }
            traversed += lengths[index]
        }
        return (bestProgress, bestDistance)
    }
}
