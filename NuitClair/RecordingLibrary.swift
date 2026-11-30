import AVFoundation
import Combine
import Foundation

@MainActor
final class RecordingLibrary: ObservableObject {
    @Published private(set) var clips: [SleepClip] = []
    @Published private(set) var errorMessage: String?

    let directory: URL
    private var indexURL: URL { directory.appending(path: "index.json") }
    private var hasLoaded = false

    init(directory: URL = URL.documentsDirectory.appending(path: "ExtraitsSommeil", directoryHint: .isDirectory)) {
        self.directory = directory
        do {
            try prepareForRecording()
        } catch {
            errorMessage = "Impossible d’ouvrir la bibliothèque : \(error.localizedDescription)"
        }
    }

    func prepareForRecording() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var directory = self.directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)

        if !hasLoaded {
            try load()
            hasLoaded = true
        }
    }

    func fileURL(for clip: SleepClip) -> URL {
        directory.appending(path: clip.fileName)
    }

    func add(_ clip: SleepClip) {
        clips.insert(clip, at: 0)
        save()
    }

    func delete(_ selectedClips: [SleepClip]) {
        var deleted: Set<UUID> = []
        var deletionError: Error?
        for clip in selectedClips {
            do {
                try FileManager.default.removeItem(at: fileURL(for: clip))
                deleted.insert(clip.id)
            } catch CocoaError.fileNoSuchFile {
                deleted.insert(clip.id)
            } catch {
                deletionError = error
            }
        }
        if !deleted.isEmpty {
            clips.removeAll { deleted.contains($0.id) }
            save()
        }
        if let deletionError {
            errorMessage = "Impossible de supprimer un extrait : \(deletionError.localizedDescription)"
        }
    }

    var totalDuration: TimeInterval {
        clips.reduce(0) { $0 + $1.duration }
    }

    private func load() throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey]
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )
        var audioFiles: [String: URL] = [:]
        for url in files where SleepClip.fileID(for: url.lastPathComponent) != nil {
            if try url.resourceValues(forKeys: keys).isRegularFile == true {
                audioFiles[url.lastPathComponent] = url
            }
        }

        let indexedClips: [SleepClip]
        do {
            let data = try Data(contentsOf: indexURL)
            indexedClips = try JSONDecoder().decode([SleepClip].self, from: data)
            errorMessage = nil
        } catch CocoaError.fileReadNoSuchFile {
            indexedClips = []
            errorMessage = nil
        } catch is DecodingError {
            indexedClips = []
            errorMessage = "L’index des extraits est illisible. Les fichiers audio lisibles restent disponibles."
        }

        var loadedClips: [SleepClip] = []
        var ids: Set<UUID> = []
        for clip in indexedClips where audioFiles[clip.fileName] != nil {
            guard clip.duration > 0, ids.insert(clip.id).inserted else { continue }
            loadedClips.append(clip)
            audioFiles.removeValue(forKey: clip.fileName)
        }

        // A recording can outlive a failed index write or an unexpected shutdown.
        for (fileName, url) in audioFiles {
            guard let fileID = SleepClip.fileID(for: fileName),
                  let file = try? AVAudioFile(forReading: url),
                  file.length > 0, file.processingFormat.sampleRate > 0 else { continue }
            let id = ids.insert(fileID).inserted ? fileID : UUID()
            let duration = Double(file.length) / file.processingFormat.sampleRate
            let date = (try? url.resourceValues(forKeys: keys).creationDate) ?? .distantPast
            loadedClips.append(SleepClip(
                id: id, fileName: fileName, startedAt: date, duration: duration, peakDecibels: nil
            ))
        }

        clips = loadedClips.sorted { $0.startedAt > $1.startedAt }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(clips)
            try data.write(to: indexURL, options: .atomic)
            errorMessage = nil
        } catch {
            errorMessage = "Impossible de mettre à jour l’index des extraits : \(error.localizedDescription)"
        }
    }
}
