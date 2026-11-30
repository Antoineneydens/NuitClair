import AVFoundation
import Combine

@MainActor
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
    @Published private(set) var speechAnalysisUnavailable = false
    var canPlayClips: Bool { !state.isListening && state != .requestingPermission }

    @Published var sensitivity: Sensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: "sensitivity")
            capture?.update(sensitivity: sensitivity, tailDuration: tailDuration)
        }
    }
    @Published var tailDuration: TimeInterval {
        didSet {
            UserDefaults.standard.set(tailDuration, forKey: "tailDuration")
            capture?.update(sensitivity: sensitivity, tailDuration: tailDuration)
        }
    }

    let library: RecordingLibrary
    let player: ClipPlayer
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var capture: ClipCapture?
    private var captureID: UUID?

    init(library: RecordingLibrary, player: ClipPlayer) {
        self.library = library
        self.player = player
        let storedSensitivity = UserDefaults.standard.string(forKey: "sensitivity")
        sensitivity = Sensitivity(rawValue: storedSensitivity ?? "") ?? .balanced
        let storedTail = UserDefaults.standard.double(forKey: "tailDuration")
        tailDuration = (10...40).contains(storedTail) ? storedTail : 25
        super.init()

        let notifications = NotificationCenter.default
        notifications.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: session
        )
        notifications.addObserver(
            self, selector: #selector(handleEngineChange(_:)),
            name: .AVAudioEngineConfigurationChange, object: nil
        )
        notifications.addObserver(
            self, selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification, object: session
        )
    }

    func toggle() {
        state.isListening ? stop() : start()
    }

    func togglePlayback(of clip: SleepClip) {
        guard canPlayClips else { return }
        player.toggle(clip, at: library.fileURL(for: clip))
    }

    private func start() {
        guard canPlayClips else { return }
        player.stop()
        state = .requestingPermission

        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            beginListening()
        case .undetermined:
            Task {
                if await AVAudioApplication.requestRecordPermission() {
                    beginListening()
                } else {
                    denyMicrophone()
                }
            }
        case .denied:
            denyMicrophone()
        @unknown default:
            denyMicrophone()
        }
    }

    private func denyMicrophone() {
        state = .unavailable("L’accès au microphone est désactivé. Activez-le dans Réglages > NuitClair.")
    }

    private func beginListening() {
        do {
            try library.prepareForRecording()
        } catch {
            state = .unavailable("Le stockage des extraits est indisponible : \(error.localizedDescription)")
            return
        }

        let engine = AVAudioEngine()
        var tapInstalled = false
        var sessionActivated = false
        do {
            try session.setCategory(.record, mode: .measurement, options: [.allowBluetoothHFP])
            try session.setActive(true)
            sessionActivated = true

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32 else {
                throw CocoaError(.featureUnsupported, userInfo: [
                    NSLocalizedDescriptionKey: "Aucune entrée audio compatible n’est disponible."
                ])
            }

            let id = UUID()
            speechAnalysisUnavailable = false
            let capture = ClipCapture(
                directory: library.directory, format: format, sensitivity: sensitivity, tailDuration: tailDuration
            ) { [weak self] event in
                DispatchQueue.main.async { [weak self] in self?.receive(event, from: id) }
            }

            input.installTap(onBus: 0, bufferSize: 2_048, format: nil) { @Sendable buffer, _ in
                capture.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()

            self.engine = engine
            self.capture = capture
            captureID = id
            state = .listening(.now)
        } catch {
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
            }
            engine.stop()
            if sessionActivated {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
            state = .unavailable("Le microphone n’a pas pu démarrer : \(error.localizedDescription)")
        }
    }

    private func stop(because message: String? = nil) {
        guard let engine else { return }
        captureID = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        capture?.stop()
        capture = nil
        self.engine = nil

        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        liveDecibels = -80
        isCapturingClip = false
        state = message.map(State.unavailable) ?? .ready
    }

    private func receive(_ event: ClipCapture.Event, from id: UUID) {
        switch event {
        case .clip(let clip):
            // The final clip can arrive after the user stops the night.
            library.add(clip)
        case .level(let decibels, let isCapturing):
            guard id == captureID else { return }
            liveDecibels = decibels
            isCapturingClip = isCapturing
        case .failed(let message):
            guard id == captureID else { return }
            stop(because: "Impossible d’enregistrer un extrait : \(message)")
        case .speechAnalysisUnavailable:
            guard id == captureID else { return }
            speechAnalysisUnavailable = true
        }
    }

    @objc private nonisolated func handleInterruption(_ notification: Notification) {
        guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              type == AVAudioSession.InterruptionType.began.rawValue else { return }
        DispatchQueue.main.async { [weak self] in
            self?.player.stop()
            self?.stop(because: "L’enregistrement a été interrompu par iOS ou une autre application.")
        }
    }

    @objc private nonisolated func handleEngineChange(_ notification: Notification) {
        guard let changedEngine = notification.object as? AVAudioEngine else { return }
        let id = ObjectIdentifier(changedEngine)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            player.handleEngineChange(id)
            guard let engine, ObjectIdentifier(engine) == id, !engine.isRunning else { return }
            stop(because: "L’enregistrement s’est arrêté après un changement de microphone.")
        }
    }

    @objc private nonisolated func handleMediaServicesReset(_: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.player.stop()
            self?.stop(because: "L’enregistrement s’est arrêté après un redémarrage des services audio.")
        }
    }
}
