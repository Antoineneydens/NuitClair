import AVFoundation
import Combine
import Foundation

final class SleepRecorder: NSObject, ObservableObject {
    enum State: Equatable {
        case ready
        case requestingPermission
        case listening(Date)
        case unavailable(String)

        var isListening: Bool {
            if case .listening = self { return true }
            return false
        }
    }

    @Published private(set) var state: State = .ready
    @Published private(set) var liveDecibels: Double = -80
    @Published private(set) var isCapturingClip = false
    @Published private(set) var currentClipDuration: TimeInterval = 0
    @Published var sensitivity: Sensitivity {
        didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "sensitivity") }
    }
    @Published var tailDuration: TimeInterval {
        didSet { UserDefaults.standard.set(tailDuration, forKey: "tailDuration") }
    }

    private weak var library: RecordingLibrary?
    private let engine = AVAudioEngine()
    private let session = AVAudioSession.sharedInstance()
    private let audioQueue = DispatchQueue(label: "app.nuitclair.audio", qos: .userInitiated)
    private var preRoll: [AVAudioPCMBuffer] = []
    private var preRollDuration: TimeInterval = 0
    private var activeFile: AVAudioFile?
    private var activeClip: SleepClip?
    private var captureStartedAt: Date?
    private var lastInterestingSoundAt: Date?
    private var noiseFloor: Double = -62
    private var consecutiveLoudBuffers = 0
    private var lastUIUpdate = Date.distantPast
    private let maxClipDuration: TimeInterval = 45
    private let preRollLimit: TimeInterval = 2

    override init() {
        let storedSensitivity = UserDefaults.standard.string(forKey: "sensitivity")
        sensitivity = Sensitivity(rawValue: storedSensitivity ?? "") ?? .balanced
        let storedTail = UserDefaults.standard.double(forKey: "tailDuration")
        tailDuration = storedTail == 0 ? 25 : storedTail
        super.init()
    }

    func configure(library: RecordingLibrary) {
        self.library = library
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: session
        )
    }

    func toggle() {
        state.isListening ? stop() : start()
    }

    func start() {
        guard !state.isListening else { return }
        state = .requestingPermission
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            beginListening()
        case .denied:
            state = .unavailable("L’accès au microphone est désactivé. Activez-le dans Réglages > NuitClair.")
        case .undetermined:
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    granted ? self?.beginListening() : self?.denyMicrophone()
                }
            }
        @unknown default:
            denyMicrophone()
        }
    }

    func stop() {
        guard state.isListening else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        audioQueue.sync {
            finishActiveClip()
            preRoll.removeAll()
            preRollDuration = 0
        }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        state = .ready
        isCapturingClip = false
        currentClipDuration = 0
    }

    private func denyMicrophone() {
        state = .unavailable("L’accès au microphone est nécessaire pour écouter la nuit.")
    }

    private func beginListening() {
        do {
            try session.setCategory(.record, mode: .measurement, options: [.allowBluetoothHFP])
            try session.setActive(true)

            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2_048, format: input.outputFormat(forBus: 0)) { [weak self] buffer, _ in
                // AVAudioEngine owns this buffer only for the tap callback. Copy it before
                // handing it to our serial processing queue.
                guard let copiedBuffer = self?.copy(buffer) else { return }
                self?.audioQueue.async {
                    self?.process(buffer: copiedBuffer)
                }
            }
            engine.prepare()
            try engine.start()
            state = .listening(Date())
        } catch {
            state = .unavailable("Le microphone n’a pas pu démarrer : \(error.localizedDescription)")
        }
    }

    private func process(buffer: AVAudioPCMBuffer) {
        let now = Date()
        let decibels = measuredDecibels(buffer)
        let threshold = max(sensitivity.minimumDecibels, noiseFloor + 14)
        let isInteresting = decibels > threshold

        if activeFile == nil {
            noiseFloor = (noiseFloor * 0.985) + (min(decibels, noiseFloor + 3) * 0.015)
            appendToPreRoll(buffer)
            consecutiveLoudBuffers = isInteresting ? consecutiveLoudBuffers + 1 : 0
            if consecutiveLoudBuffers >= 3 {
                beginClip(with: buffer, at: now, peak: decibels)
                lastInterestingSoundAt = now
            }
        } else {
            write(buffer)
            if isInteresting {
                lastInterestingSoundAt = now
                updatePeak(decibels)
            }
            finishIfNeeded(at: now)
        }

        if now.timeIntervalSince(lastUIUpdate) > 0.12 {
            lastUIUpdate = now
            let duration = captureStartedAt.map { now.timeIntervalSince($0) } ?? 0
            DispatchQueue.main.async { [weak self] in
                self?.liveDecibels = decibels
                self?.currentClipDuration = duration
            }
        }
    }

    private func beginClip(with buffer: AVAudioPCMBuffer, at date: Date, peak: Double) {
        guard activeFile == nil else { return }
        let id = UUID()
        let fileName = "nuitclair-\(id.uuidString).m4a"
        let clip = SleepClip(fileName: fileName, startedAt: date, peakDecibels: peak)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            activeFile = try AVAudioFile(forWriting: clip.fileURL, settings: settings)
            activeClip = clip
            captureStartedAt = date.addingTimeInterval(-preRollDuration)
            preRoll.forEach(write)
            preRoll.removeAll()
            preRollDuration = 0
            DispatchQueue.main.async { [weak self] in
                self?.isCapturingClip = true
            }
        } catch {
            activeFile = nil
            activeClip = nil
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer) {
        do {
            try activeFile?.write(from: buffer)
        } catch {
            finishActiveClip()
        }
    }

    private func updatePeak(_ decibels: Double) {
        guard var clip = activeClip else { return }
        clip.peakDecibels = max(clip.peakDecibels, decibels)
        activeClip = clip
    }

    private func finishIfNeeded(at date: Date) {
        guard let started = captureStartedAt else { return }
        let elapsed = date.timeIntervalSince(started)
        let quietFor = date.timeIntervalSince(lastInterestingSoundAt ?? started)
        if elapsed >= maxClipDuration || quietFor >= tailDuration {
            finishActiveClip()
        }
    }

    private func finishActiveClip() {
        guard var clip = activeClip else { return }
        clip.duration = max(0, Date().timeIntervalSince(captureStartedAt ?? clip.startedAt))
        activeFile = nil
        activeClip = nil
        captureStartedAt = nil
        lastInterestingSoundAt = nil
        consecutiveLoudBuffers = 0
        DispatchQueue.main.async { [weak self] in
            self?.isCapturingClip = false
            self?.currentClipDuration = 0
            self?.library?.add(clip)
        }
    }

    private func appendToPreRoll(_ buffer: AVAudioPCMBuffer) {
        guard let copy = copy(buffer) else { return }
        preRoll.append(copy)
        let seconds = Double(copy.frameLength) / copy.format.sampleRate
        preRollDuration += seconds
        while preRollDuration > preRollLimit, let first = preRoll.first {
            preRoll.removeFirst()
            preRollDuration -= Double(first.frameLength) / first.format.sampleRate
        }
    }

    private func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        guard let source = buffer.floatChannelData, let target = copy.floatChannelData else { return nil }
        for channel in 0..<Int(buffer.format.channelCount) {
            target[channel].update(from: source[channel], count: Int(buffer.frameLength))
        }
        return copy
    }

    private func measuredDecibels(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channels = buffer.floatChannelData else { return -80 }
        let samples = channels[0]
        let count = Int(buffer.frameLength)
        guard count > 0 else { return -80 }
        var sum: Float = 0
        for index in 0..<count { sum += samples[index] * samples[index] }
        let rms = sqrt(sum / Float(count))
        return max(-80, 20 * log10(Double(max(rms, 0.000_000_1))))
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue),
              type == .began else { return }
        DispatchQueue.main.async { [weak self] in
            self?.stop()
            self?.state = .unavailable("L’enregistrement a été interrompu par iOS ou une autre application.")
        }
    }
}
