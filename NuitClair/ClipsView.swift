import AVFoundation
import SwiftUI

struct ClipsView: View {
    @EnvironmentObject private var library: RecordingLibrary
    @StateObject private var player = ClipPlayer()

    var body: some View {
        NavigationStack {
            Group {
                if library.clips.isEmpty {
                    ContentUnavailableView(
                        "Aucun extrait",
                        systemImage: "waveform.slash",
                        description: Text("Les moments détectés pendant vos prochaines nuits apparaîtront ici.")
                    )
                } else {
                    List {
                        Section {
                            HStack {
                                Label("\(library.clips.count) extrait\(library.clips.count > 1 ? "s" : "")", systemImage: "waveform")
                                Spacer()
                                Text(library.totalDuration.clockText)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Section("Enregistrements") {
                            ForEach(library.clips) { clip in
                                ClipRow(clip: clip, player: player)
                            }
                            .onDelete { offsets in
                                offsets.map { library.clips[$0] }.forEach(library.delete)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Extraits")
        }
    }
}

private struct ClipRow: View {
    let clip: SleepClip
    @ObservedObject var player: ClipPlayer

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle(clip) } label: {
                Image(systemName: player.playingID == clip.id ? "stop.fill" : "play.fill")
                    .frame(width: 38, height: 38)
                    .background(Color.indigo.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                Text(clip.startedAt.clipDateText)
                    .font(.subheadline.weight(.medium))
                Text("\(clip.duration.clockText) · pic \(Int(clip.peakDecibels)) dB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityLabel("Extrait du \(clip.startedAt.clipDateText)")
    }
}

final class ClipPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingID: UUID?
    private var audioPlayer: AVAudioPlayer?

    func toggle(_ clip: SleepClip) {
        if playingID == clip.id {
            stop()
            return
        }
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: clip.fileURL)
            audioPlayer?.delegate = self
            audioPlayer?.play()
            playingID = clip.id
        } catch {
            stop()
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        stop()
    }

    private func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
        playingID = nil
    }
}

