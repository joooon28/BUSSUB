import SwiftUI

@main
struct BusSubwayApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { JourneyLocationTracker.shared.start() }
        }
    }
}
