import AVFoundation
import Foundation
import SoundAnalysis

// The tap hands off its own copy of each buffer. All capture state lives on the serial queue.
final class ClipCapture: @unchecked Sendable {
    enum Event: Sendable {
        case level(Double, isCapturing: Bool)
        case clip(SleepClip)
        case failed(String)
        case speechAnalysisUnavailable
    }

    private final class SpeechObserver: NSObject, SNResultsObserving {
        let onClassification: (TimeInterval, Double) -> Void
        let onFailure: () -> Void

        init(onClassification: @escaping (TimeInterval, Double) -> Void, onFailure: @escaping () -> Void) {
            self.onClassification = onClassification
            self.onFailure = onFailure
        }

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let speechConfidence = result.classifications
                .filter { $0.identifier == "speech" || $0.identifier == "whispering" }
                .map(\.confidence)
                .max() ?? 0
            onClassification(result.timeRange.end.seconds, speechConfidence)
        }

        func request(_ request: SNRequest, didFailWithError error: Error) {
            onFailure()
        }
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
        let streamStart: TimeInterval
        var file: AVAudioFile?
        var duration: TimeInterval = 0
        var quietDuration: TimeInterval = 0
        var peakDecibels: Double = -80
        var containsSpeech = false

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
    private var loudDuration: TimeInterval = 0
    private var previousSpeechCandidateEnd: TimeInterval?
    private var lastClassificationEnd: TimeInterval = 0
    private var lastLevelUpdate: TimeInterval = 0
    private let maxClipDuration: TimeInterval = 45
    private let preRollLimit: TimeInterval = 3
    private let sampleRate: Double
    private let rumbleCoefficient: Float
    private var channelBaselines: [Float]
    private var nextFrame: AVAudioFramePosition = 0
    private var speechAnalyzer: SNAudioStreamAnalyzer?
    private var speechObserver: SpeechObserver?

    init(
        directory: URL,
        format: AVAudioFormat,
        sensitivity: Sensitivity,
        tailDuration: TimeInterval,
        report: @escaping @Sendable (Event) -> Void
    ) {
        self.directory = directory
        self.sampleRate = format.sampleRate
        self.rumbleCoefficient = Float(1 - exp(-2 * .pi * 140 / format.sampleRate))
        self.channelBaselines = Array(repeating: 0, count: Int(format.channelCount))
        self.sensitivity = sensitivity
        self.tailDuration = tailDuration
        self.report = report
        let observer = SpeechObserver { [weak self] end, confidence in
            guard let self else { return }
            self.queue.async { self.handleClassification(endingAt: end, confidence: confidence) }
        } onFailure: { [weak self] in
            guard let self else { return }
            self.queue.async { self.disableSpeechAnalysis() }
        }
        do {
            let analyzer = SNAudioStreamAnalyzer(format: format)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 0.75, preferredTimescale: 16_000)
            request.overlapFactor = 0.67
            try analyzer.add(request, withObserver: observer)
            speechObserver = observer
            speechAnalyzer = analyzer
        } catch {
            report(.speechAnalysisUnavailable)
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = Self.copyBuffer(buffer, frames: buffer.frameLength) else { return }
        let sample = Sample(buffer: copy, date: .now)
        queue.async { self.process(sample) }
    }

    private static func copyBuffer(_ buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard frames > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: frames),
              let source = buffer.floatChannelData, let target = copy.floatChannelData else { return nil }
        copy.frameLength = frames
        if buffer.format.isInterleaved {
            target[0].update(from: source[0], count: Int(frames) * buffer.stride)
        } else {
            for channel in 0..<Int(buffer.format.channelCount) {
                target[channel].update(from: source[channel], count: Int(frames))
            }
        }

        return copy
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
            speechAnalyzer?.removeAllRequests()
            speechAnalyzer = nil
            speechObserver = nil
            finishClip()
            preRoll.removeAll()
        }
    }

    private func process(_ sample: Sample) {
        guard acceptsSamples else { return }
        let decibels = sample.decibels
        let detectionLevel = analyze(sample) ?? decibels
        nextFrame += AVAudioFramePosition(sample.buffer.frameLength)
        let isLoud = detectionLevel > max(sensitivity.minimumDecibels, noiseFloor + 14)
        let wasCapturing = activeClip != nil

        do {
            if wasCapturing {
                try continueClip(with: sample, decibels: decibels, isLoud: isLoud)
            } else {
                // Keep adaptation and the trigger duration independent of the microphone's buffer size.
                let adaptation = 1 - exp(-sample.duration / 3)
                noiseFloor += (min(detectionLevel, noiseFloor + 3) - noiseFloor) * adaptation
                preRoll.append((sample, decibels))
                preRollDuration += sample.duration
                while preRollDuration > preRollLimit, preRoll.count > 1 {
                    preRollDuration -= preRoll.removeFirst().sample.duration
                }
                loudDuration = isLoud ? loudDuration + sample.duration : 0
                if loudDuration >= 0.24 {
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

    private func analyze(_ sample: Sample) -> Double? {
        guard let analysisBuffer = Self.copyBuffer(sample.buffer, frames: sample.buffer.frameLength),
              let channels = analysisBuffer.floatChannelData,
              Int(analysisBuffer.format.channelCount) == channelBaselines.count else { return nil }
        let frames = Int(analysisBuffer.frameLength)
        let stride = analysisBuffer.stride
        var meanSquare = 0.0
        var peak: Float = 0

        // Filter and boost a separate copy so the saved clip keeps the original audio.
        for channel in channelBaselines.indices {
            var baseline = channelBaselines[channel]
            var energy = 0.0
            for frame in 0..<frames {
                let index = frame * stride
                let input = channels[channel][index]
                baseline += rumbleCoefficient * (input - baseline)
                let filtered = input - baseline
                channels[channel][index] = filtered
                energy += Double(filtered) * Double(filtered)
                peak = max(peak, abs(filtered))
            }
            channelBaselines[channel] = baseline
            meanSquare = max(meanSquare, energy / Double(frames))
        }

        if let speechAnalyzer {
            let gain = min(4, 0.95 / max(peak, 0.0001))
            for channel in channelBaselines.indices {
                for frame in 0..<frames {
                    channels[channel][frame * stride] *= gain
                }
            }
            speechAnalyzer.analyze(analysisBuffer, atAudioFramePosition: nextFrame)
        }
        return max(-80, 10 * log10(meanSquare))
    }

    private func disableSpeechAnalysis() {
        guard acceptsSamples, speechAnalyzer != nil else { return }
        speechAnalyzer?.removeAllRequests()
        speechAnalyzer = nil
        speechObserver = nil
        report(.speechAnalysisUnavailable)
    }

    private func handleClassification(endingAt end: TimeInterval, confidence: Double) {
        guard acceptsSamples, speechAnalyzer != nil, end.isFinite, end > lastClassificationEnd else { return }
        lastClassificationEnd = end
        let streamTime = Double(nextFrame) / sampleRate
        let age = max(0, streamTime - end)
        guard age < preRollLimit, confidence >= 0.4 else {
            previousSpeechCandidateEnd = nil
            return
        }

        // A strong result can keep a short utterance. A weaker result needs a second window.
        let previousEnd = previousSpeechCandidateEnd
        previousSpeechCandidateEnd = end
        guard confidence >= 0.58 || previousEnd.map({ end - $0 <= 0.45 }) == true else { return }

        if let activeClip {
            guard end > activeClip.streamStart else { return }
            self.activeClip?.containsSpeech = true
            self.activeClip?.quietDuration = min(activeClip.quietDuration, age)
            return
        }

        guard age < preRollDuration, let sample = preRoll.last?.sample else { return }
        do {
            try beginClip(endingWith: sample)
            activeClip?.containsSpeech = true
            activeClip?.quietDuration = age
            report(.level(sample.decibels, isCapturing: true))
        } catch {
            acceptsSamples = false
            finishClip()
            report(.failed(error.localizedDescription))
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
            activeClip = ActiveClip(
                id: id, startedAt: sample.date.addingTimeInterval(-preRollDuration),
                streamStart: Double(nextFrame) / sampleRate - preRollDuration, file: file
            )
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

        if !shouldFinish {
            try activeClip?.write(sample, decibels: decibels)
        } else {
            let frames = AVAudioFrameCount(max(0, remaining * sample.buffer.format.sampleRate).rounded())
            if frames > 0 {
                guard let buffer = Self.copyBuffer(sample.buffer, frames: min(frames, sample.buffer.frameLength)) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try activeClip?.write(Sample(buffer: buffer, date: sample.date), decibels: decibels)
            }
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
        loudDuration = 0

        let fileName = SleepClip.fileName(for: clip.id)
        guard clip.duration > 0 else {
            try? FileManager.default.removeItem(at: directory.appending(path: fileName))
            return
        }
        report(.clip(SleepClip(
            id: clip.id, fileName: fileName, startedAt: clip.startedAt,
            duration: clip.duration, peakDecibels: clip.peakDecibels, containsSpeech: clip.containsSpeech
        )))
    }
}
