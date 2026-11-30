import AVFoundation
import Foundation

// The tap hands off its own copy of each buffer. All capture state lives on the serial queue.
final class ClipCapture: @unchecked Sendable {
    enum Event: Sendable {
        case level(Double, isCapturing: Bool)
        case clip(SleepClip)
        case failed(String)
    }

    private struct Sample: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        let date: Date

        var duration: TimeInterval { Double(buffer.frameLength) / buffer.format.sampleRate }

        var decibels: Double {
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return -80 }
            let frames = Int(buffer.frameLength)
            let stride = buffer.stride
            var meanSquare: Double = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                var sum: Double = 0
                for index in 0..<frames {
                    let sample = Double(channels[channel][index * stride])
                    sum += sample * sample
                }
                meanSquare = max(meanSquare, sum / Double(frames))
            }
            return max(-80, 10 * log10(meanSquare))
        }
    }

    private struct ActiveClip {
        let id: UUID
        let startedAt: Date
        var file: AVAudioFile?
        var duration: TimeInterval = 0
        var quietDuration: TimeInterval = 0
        var peakDecibels: Double = -80

        mutating func write(_ sample: Sample, decibels: Double) throws {
            try file?.write(from: sample.buffer)
            duration += sample.duration
            peakDecibels = max(peakDecibels, decibels)
        }
    }

    private let directory: URL
    private let report: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "app.nuitclair.audio", qos: .userInitiated)
    private var sensitivity: Sensitivity
    private var tailDuration: TimeInterval
    private var acceptsSamples = true
    private var preRoll: [(sample: Sample, decibels: Double)] = []
    private var preRollDuration: TimeInterval = 0
    private var activeClip: ActiveClip?
    private var noiseFloor: Double = -62
    private var consecutiveLoudBuffers = 0
    private var lastLevelUpdate: TimeInterval = 0
    private let maxClipDuration: TimeInterval = 45
    private let preRollLimit: TimeInterval = 2

    init(
        directory: URL,
        sensitivity: Sensitivity,
        tailDuration: TimeInterval,
        report: @escaping @Sendable (Event) -> Void
    ) {
        self.directory = directory
        self.sensitivity = sensitivity
        self.tailDuration = tailDuration
        self.report = report
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let source = buffer.floatChannelData, let target = copy.floatChannelData else { return }
        copy.frameLength = buffer.frameLength
        if buffer.format.isInterleaved {
            target[0].update(from: source[0], count: Int(buffer.frameLength) * buffer.stride)
        } else {
            for channel in 0..<Int(buffer.format.channelCount) {
                target[channel].update(from: source[channel], count: Int(buffer.frameLength))
            }
        }

        let sample = Sample(buffer: copy, date: .now)
        queue.async { self.process(sample) }
    }

    func update(sensitivity: Sensitivity, tailDuration: TimeInterval) {
        queue.async {
            self.sensitivity = sensitivity
            self.tailDuration = tailDuration
        }
    }

    func stop() {
        queue.sync {
            acceptsSamples = false
            finishClip()
            preRoll.removeAll()
        }
    }

    private func process(_ sample: Sample) {
        guard acceptsSamples else { return }
        let decibels = sample.decibels
        let isLoud = decibels > max(sensitivity.minimumDecibels, noiseFloor + 14)
        let wasCapturing = activeClip != nil

        do {
            if wasCapturing {
                try continueClip(with: sample, decibels: decibels, isLoud: isLoud)
            } else {
                noiseFloor = (noiseFloor * 0.985) + (min(decibels, noiseFloor + 3) * 0.015)
                preRoll.append((sample, decibels))
                preRollDuration += sample.duration
                while preRollDuration > preRollLimit, preRoll.count > 1 {
                    preRollDuration -= preRoll.removeFirst().sample.duration
                }
                consecutiveLoudBuffers = isLoud ? consecutiveLoudBuffers + 1 : 0
                if consecutiveLoudBuffers >= 3 {
                    try beginClip(endingWith: sample)
                }
            }
        } catch {
            acceptsSamples = false
            finishClip()
            report(.failed(error.localizedDescription))
            return
        }

        let isCapturing = activeClip != nil
        let now = ProcessInfo.processInfo.systemUptime
        if wasCapturing != isCapturing || now - lastLevelUpdate >= 0.12 {
            lastLevelUpdate = now
            report(.level(decibels, isCapturing: isCapturing))
        }
    }

    private func beginClip(endingWith sample: Sample) throws {
        let id = UUID()
        let url = directory.appending(path: SleepClip.fileName(for: id))
        let format = sample.buffer.format
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            let file = try AVAudioFile(
                forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved
            )
            activeClip = ActiveClip(id: id, startedAt: sample.date.addingTimeInterval(-preRollDuration), file: file)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        for (sample, decibels) in preRoll {
            try activeClip?.write(sample, decibels: decibels)
        }
        preRoll.removeAll()
        preRollDuration = 0
    }

    private func continueClip(with sample: Sample, decibels: Double, isLoud: Bool) throws {
        guard let duration = activeClip?.duration, let quietDuration = activeClip?.quietDuration else { return }
        let remaining = min(maxClipDuration - duration, isLoud ? .infinity : tailDuration - quietDuration)
        let shouldFinish = sample.duration >= remaining

        if shouldFinish {
            let frames = max(0, remaining * sample.buffer.format.sampleRate)
            sample.buffer.frameLength = min(sample.buffer.frameLength, AVAudioFrameCount(frames.rounded()))
        }
        if sample.buffer.frameLength > 0 {
            try activeClip?.write(sample, decibels: decibels)
        }
        activeClip?.quietDuration = isLoud ? 0 : quietDuration + sample.duration

        if shouldFinish {
            finishClip()
        }
    }

    private func finishClip() {
        guard var clip = activeClip else { return }
        activeClip = nil
        clip.file = nil
        consecutiveLoudBuffers = 0

        let fileName = SleepClip.fileName(for: clip.id)
        guard clip.duration > 0 else {
            try? FileManager.default.removeItem(at: directory.appending(path: fileName))
            return
        }
        report(.clip(SleepClip(
            id: clip.id, fileName: fileName, startedAt: clip.startedAt,
            duration: clip.duration, peakDecibels: clip.peakDecibels
        )))
    }
}
