import SwiftUI

@main
struct GeoPingApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var tracker = LocationTracker()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(tracker)
                .onAppear {
                    tracker.bind(settings: settings)
                    if settings.trackingEnabled && settings.isConfigured {
                        tracker.startTracking()
                    }
                }
        }
    }
}
