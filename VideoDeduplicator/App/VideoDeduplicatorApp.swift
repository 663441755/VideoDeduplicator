import SwiftUI

@main
struct VideoDeduplicatorApp: App {
    @StateObject private var scanner = VideoScanner()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(scanner)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
    }
}
