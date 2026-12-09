import SwiftUI

@main
struct ScreenCapturePOCApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var captureManager = ScreenCaptureManager()

    var body: some Scene {
        WindowGroup {
            ContentView(manager: captureManager)
                .onAppear {
                    captureManager.updateScenePhase(scenePhase)
                }
                .onChange(of: scenePhase) { _, phase in
                    captureManager.updateScenePhase(phase)
                }
        }
    }
}
