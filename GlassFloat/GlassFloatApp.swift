import SwiftUI

@main
struct GlassFloatApp: App {
    @StateObject private var pipManager = PiPManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pipManager)
        }
    }
}
