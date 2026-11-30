import SwiftUI

@main
struct NuitClairApp: App {
    @StateObject private var recorder = SleepRecorder(library: RecordingLibrary(), player: ClipPlayer())

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(recorder.library)
                .environmentObject(recorder.player)
                .environmentObject(recorder)
        }
    }
}

