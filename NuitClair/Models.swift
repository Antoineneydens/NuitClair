import Foundation

struct SleepClip: Identifiable, Codable, Hashable {
    let id: UUID
    let fileName: String
    let startedAt: Date
    var duration: TimeInterval
    var peakDecibels: Double

    init(id: UUID = UUID(), fileName: String, startedAt: Date, duration: TimeInterval = 0, peakDecibels: Double) {
        self.id = id
        self.fileName = fileName
        self.startedAt = startedAt
        self.duration = duration
        self.peakDecibels = peakDecibels
    }

    var fileURL: URL {
        RecordingPaths.recordingsDirectory.appendingPathComponent(fileName)
    }
}

enum Sensitivity: String, CaseIterable, Identifiable, Codable {
    case calm
    case balanced
    case sensitive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calm: "Calme"
        case .balanced: "Équilibrée"
        case .sensitive: "Sensible"
        }
    }

    var minimumDecibels: Double {
        switch self {
        case .calm: -31
        case .balanced: -38
        case .sensitive: -45
        }
    }
}

enum RecordingPaths {
    static var recordingsDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("ExtraitsSommeil", isDirectory: true)
    }

    static var indexURL: URL {
        recordingsDirectory.appendingPathComponent("index.json")
    }
}

extension TimeInterval {
    var clockText: String {
        let total = Int(self.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

extension Date {
    var clipDateText: String {
        formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }
}

