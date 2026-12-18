import Foundation

enum BusBoardingWindow {
    /// A bus is boardable only after reaching the stop and keeping a boarding margin.
    static func canBoard(etaMinutes: Int, walkingSeconds: Int,
                         arrivalOffsetSeconds: Int = 0, marginSeconds: Int = 120) -> Bool {
        guard etaMinutes >= 0, walkingSeconds >= 0,
              arrivalOffsetSeconds >= 0, marginSeconds >= 0 else { return false }
        return etaMinutes * 60 >= arrivalOffsetSeconds + walkingSeconds + marginSeconds
    }
}
