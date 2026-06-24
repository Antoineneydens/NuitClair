import Foundation

@MainActor
final class RecordingLibrary: ObservableObject {
    @Published private(set) var clips: [SleepClip] = []

    init() {
        try? FileManager.default.createDirectory(
            at: RecordingPaths.recordingsDirectory,
            withIntermediateDirectories: true
        )
        load()
    }

    func add(_ clip: SleepClip) {
        clips.insert(clip, at: 0)
        save()
    }

    func update(_ clip: SleepClip) {
        guard let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips[index] = clip
        save()
    }

    func delete(_ clip: SleepClip) {
        try? FileManager.default.removeItem(at: clip.fileURL)
        clips.removeAll { $0.id == clip.id }
        save()
    }

    var totalDuration: TimeInterval {
        clips.reduce(0) { $0 + $1.duration }
    }

    private func load() {
        guard let data = try? Data(contentsOf: RecordingPaths.indexURL),
              let decoded = try? JSONDecoder().decode([SleepClip].self, from: data) else { return }
        clips = decoded.sorted { $0.startedAt > $1.startedAt }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(clips) else { return }
        try? data.write(to: RecordingPaths.indexURL, options: .atomic)
    }
}

