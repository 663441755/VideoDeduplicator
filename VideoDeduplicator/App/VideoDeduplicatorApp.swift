import SwiftUI

@main
struct VideoDeduplicatorApp: App {
    @StateObject private var queue = ProcessingQueue()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(queue)
                .preferredColorScheme(.dark)
        }
    }
}
