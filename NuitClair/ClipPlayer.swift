import AVFoundation
import Combine

@MainActor
final class ClipPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingID: UUID?
    @Published var errorMessage: String?

    private let session = AVAudioSession.sharedInstance()
    private var audioPlayer: AVAudioPlayer?
    private var sessionActive = false

    func toggle(_ clip: SleepClip, at url: URL) {
        let wasPlayingClip = playingID == clip.id
        stop()
        guard !wasPlayingClip else { return }

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            sessionActive = true
            player.delegate = self
            guard player.play() else {
                stop()
                errorMessage = "La lecture de cet extrait n’a pas pu démarrer."
                return
            }
            audioPlayer = player
            playingID = clip.id
        } catch {
            stop()
            errorMessage = "Impossible de lire cet extrait : \(error.localizedDescription)"
        }
    }

    func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
        playingID = nil
        if sessionActive {
            sessionActive = false
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finishPlayback(ObjectIdentifier(player), successfully: flag)
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finishPlayback(ObjectIdentifier(player), successfully: false)
    }

    nonisolated private func finishPlayback(_ id: ObjectIdentifier, successfully: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let audioPlayer, ObjectIdentifier(audioPlayer) == id else { return }
            stop()
            if !successfully {
                errorMessage = "La lecture de cet extrait a été interrompue."
            }
        }
    }
}
