import Foundation

struct SleepClip: Identifiable, Codable, Hashable {
    let id: UUID
    let fileName: String
    let startedAt: Date
    let duration: TimeInterval
    let peakDecibels: Double?
    var containsSpeech: Bool? = nil

    static func fileName(for id: UUID) -> String {
        "nuitclair-\(id.uuidString).m4a"
    }

    static func fileID(for fileName: String) -> UUID? {
        guard fileName.hasPrefix("nuitclair-"), fileName.hasSuffix(".m4a") else { return nil }
        return UUID(uuidString: String(fileName.dropFirst("nuitclair-".count).dropLast(".m4a".count)))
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
        case .balanced: -40
        case .sensitive: -50
        }
    }
}

extension TimeInterval {
    var clockText: String {
        let seconds = isFinite ? max(0, rounded(.down)) : 0
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3_600
            ? .hourMinuteSecond(padHourToLength: 2)
            : .minuteSecond(padMinuteToLength: 2)
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }
}

extension Date {
    var clipDateText: String {
        formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }
}

