import AVFoundation
import Combine

@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var playingID: UUID?
    @Published private(set) var isPlaying = false
    @Published var errorMessage: String?
    @Published var boost: Double = 0 {
        didSet { equalizer?.globalGain = Float(boost) }
    }

    private let session = AVAudioSession.sharedInstance()
    private var sessionActive = false
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var equalizer: AVAudioUnitEQ?
    private var audioFile: AVAudioFile?
    private var scheduledFrame: AVAudioFramePosition = 0
    private var pausedPosition: TimeInterval = 0
    private var playbackID: UUID?

    var position: TimeInterval {
        guard let audioFile, let node else { return 0 }
        guard isPlaying else { return pausedPosition }
        let elapsedFrames = node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
        return min(duration, Double(scheduledFrame + max(0, elapsedFrames)) / audioFile.processingFormat.sampleRate)
    }

    var duration: TimeInterval {
        guard let audioFile else { return 0 }
        return Double(audioFile.length) / audioFile.processingFormat.sampleRate
    }

    func seek(to position: TimeInterval) {
        guard let audioFile else { return }
        let time = min(max(0, position), duration)
        schedule(from: AVAudioFramePosition(time * audioFile.processingFormat.sampleRate))
        if isPlaying, engine?.isRunning == true { node?.play() }
    }

    func toggle(_ clip: SleepClip, at url: URL) {
        if playingID == clip.id, let engine, let node {
            if isPlaying {
                pausedPosition = position
                node.pause()
                isPlaying = false
            } else {
                do {
                    try activateSession()
                    if !engine.isRunning { try engine.start() }
                    node.play()
                    isPlaying = true
                } catch {
                    reportFailure(error)
                }
            }
            return
        }
        stop()

        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try activateSession()

            let engine = AVAudioEngine()
            let node = AVAudioPlayerNode()
            let equalizer = AVAudioUnitEQ(numberOfBands: 0)
            let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect,
                componentSubType: kAudioUnitSubType_PeakLimiter,
                componentManufacturer: kAudioUnitManufacturer_Apple,
                componentFlags: 0,
                componentFlagsMask: 0
            ))
            equalizer.globalGain = Float(boost)
            engine.attach(node)
            engine.attach(equalizer)
            engine.attach(limiter)
            let format = file.processingFormat
            engine.connect(node, to: equalizer, format: format)
            engine.connect(equalizer, to: limiter, format: format)
            engine.connect(limiter, to: engine.mainMixerNode, format: format)
            try engine.start()

            self.engine = engine
            self.node = node
            self.equalizer = equalizer
            audioFile = file
            schedule(from: 0)
            node.play()
            playingID = clip.id
            isPlaying = true
        } catch {
            reportFailure(error)
        }
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let node, let audioFile else { return }
        let id = UUID()
        playbackID = id
        node.stop()
        scheduledFrame = min(frame, audioFile.length - 1)
        pausedPosition = Double(scheduledFrame) / audioFile.processingFormat.sampleRate
        let count = AVAudioFrameCount(min(audioFile.length - scheduledFrame, AVAudioFramePosition(UInt32.max)))
        node.scheduleSegment(
            audioFile, startingFrame: scheduledFrame, frameCount: count, at: nil, completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, playbackID == id else { return }
                finishPlayback()
            }
        }
    }

    func stop() {
        playbackID = nil
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
        equalizer = nil
        audioFile = nil
        scheduledFrame = 0
        playingID = nil
        isPlaying = false
        deactivateSession()
    }

    private func finishPlayback() {
        engine?.pause()
        schedule(from: 0)
        pausedPosition = duration
        isPlaying = false
        deactivateSession()
    }

    private func activateSession() throws {
        guard !sessionActive else { return }
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        sessionActive = true
    }

    private func deactivateSession() {
        guard sessionActive else { return }
        sessionActive = false
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func handleEngineChange(_ id: ObjectIdentifier) {
        guard sessionActive, let engine, ObjectIdentifier(engine) == id, !engine.isRunning else { return }
        stop()
        errorMessage = "La sortie audio a changé. Relancez la lecture de l’extrait."
    }

    private func reportFailure(_ error: Error) {
        stop()
        errorMessage = "Impossible de lire cet extrait : \(error.localizedDescription)"
    }
}
