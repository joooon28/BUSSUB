import Foundation

@main
struct BusBoardingWindowCases {
    static func main() {
        // Five-minute walk: the bus in two minutes is missed; the one in twenty is reachable.
        precondition(!BusBoardingWindow.canBoard(etaMinutes: 2, walkingSeconds: 5 * 60))
        precondition(BusBoardingWindow.canBoard(etaMinutes: 20, walkingSeconds: 5 * 60))

        // Ten-minute walk and a bus in nine minutes cannot be recommended.
        precondition(!BusBoardingWindow.canBoard(etaMinutes: 9, walkingSeconds: 10 * 60))

        // During a subway transfer, the train ride and exit walk precede boarding.
        precondition(!BusBoardingWindow.canBoard(etaMinutes: 16,
            walkingSeconds: 4 * 60, arrivalOffsetSeconds: 12 * 60))
        precondition(BusBoardingWindow.canBoard(etaMinutes: 19,
            walkingSeconds: 4 * 60, arrivalOffsetSeconds: 12 * 60))
        print("Bus boarding cases passed")
    }
}
