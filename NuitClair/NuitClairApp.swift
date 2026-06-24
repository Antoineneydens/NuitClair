import SwiftUI

@main
struct NuitClairApp: App {
    @StateObject private var library = RecordingLibrary()
    @StateObject private var recorder = SleepRecorder()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(recorder)
                .task {
                    recorder.configure(library: library)
                }
        }
    }
}

