import SwiftUI

struct ClipsView: View {
    @EnvironmentObject private var library: RecordingLibrary
    @EnvironmentObject private var player: ClipPlayer
    @EnvironmentObject private var recorder: SleepRecorder

    var body: some View {
        let clips = library.clips
        NavigationStack {
            VStack(spacing: 0) {
                if let message = library.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                if clips.isEmpty {
                    ContentUnavailableView(
                        "Aucun extrait",
                        systemImage: "waveform.slash",
                        description: Text("Les moments détectés pendant vos prochaines nuits apparaîtront ici.")
                    )
                } else {
                    List {
                        Section {
                            LabeledContent {
                                Text(library.totalDuration.clockText)
                            } label: {
                                Label(clips.count == 1 ? "1 extrait" : "\(clips.count) extraits", systemImage: "waveform")
                            }
                        } footer: {
                            if !recorder.canPlayClips {
                                Text("La lecture est disponible après la fin de l’enregistrement.")
                            }
                        }
                        Section("Enregistrements") {
                            ForEach(clips) { clip in
                                ClipRow(
                                    clip: clip,
                                    isPlaying: player.playingID == clip.id,
                                    canPlay: recorder.canPlayClips
                                ) {
                                    recorder.togglePlayback(of: clip)
                                }
                            }
                            .onDelete { offsets in
                                let selected = offsets.map { clips[$0] }
                                if selected.contains(where: { $0.id == player.playingID }) {
                                    player.stop()
                                }
                                library.delete(selected)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Extraits")
            .alert(
                "Lecture impossible",
                isPresented: Binding(
                    get: { player.errorMessage != nil },
                    set: { if !$0 { player.errorMessage = nil } }
                ),
                presenting: player.errorMessage
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
        }
    }
}

private struct ClipRow: View {
    let clip: SleepClip
    let isPlaying: Bool
    let canPlay: Bool
    let play: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                Label(isPlaying ? "Arrêter la lecture" : "Lire l’extrait", systemImage: isPlaying ? "stop.fill" : "play.fill")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .background(Color.indigo.opacity(0.12), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)

            VStack(alignment: .leading, spacing: 3) {
                Text(clip.startedAt.clipDateText)
                    .font(.subheadline.weight(.medium))
                Group {
                    if let peak = clip.peakDecibels {
                        Text("\(clip.duration.clockText) · pic \(peak.formatted(.number.precision(.fractionLength(0)))) dBFS")
                    } else {
                        Text(clip.duration.clockText)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
    }
}
