import SwiftUI

struct ClipsView: View {
    @EnvironmentObject private var library: RecordingLibrary
    @EnvironmentObject private var player: ClipPlayer
    @EnvironmentObject private var recorder: SleepRecorder
    @Environment(\.calendar) private var calendar

    private var days: [(date: Date, clips: [SleepClip])] {
        Dictionary(grouping: library.clips) { calendar.startOfDay(for: $0.startedAt) }
            .map { (date: $0.key, clips: $0.value) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = library.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                }
                if recorder.state.isListening {
                    Section {
                        Label("Nuit en cours", systemImage: "waveform.circle.fill")
                            .font(.headline)
                        Text("Terminez la nuit pour écouter vos extraits.")
                            .foregroundStyle(.secondary)
                        Button("Terminer la nuit", action: recorder.toggle)
                    }
                }
                if library.clips.isEmpty {
                    ContentUnavailableView(
                        "Aucun extrait",
                        systemImage: "waveform",
                        description: Text("Les sons détectés apparaîtront ici après chaque extrait.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                ForEach(days, id: \.date) { day in
                    Section {
                        ForEach(day.clips) { clip in
                            clipRow(clip)
                        }
                    } header: {
                        Text(day.date, format: .dateTime.weekday(.wide).day().month(.wide).year())
                            .textCase(nil)
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .listStyle(.insetGrouped)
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

    private func clipRow(_ clip: SleepClip) -> some View {
        let isSelected = player.playingID == clip.id
        let isPlaying = isSelected && player.isPlaying

        return VStack(alignment: .leading, spacing: 12) {
            Button {
                recorder.togglePlayback(of: clip)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.headline)
                        .foregroundStyle(isSelected ? Color.white : Color.indigo)
                        .frame(width: 48, height: 48)
                        .background(isSelected ? Color.indigo : Color.indigo.opacity(0.12), in: .circle)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(clip.startedAt, format: .dateTime.hour().minute())
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(clip.duration.clockText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if clip.containsSpeech == true {
                            Label("Parole détectée", systemImage: "person.wave.2")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.indigo)
                        } else if clip.containsSpeech == false {
                            Label("Son détecté", systemImage: "waveform")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!recorder.canPlayClips)
            .opacity(recorder.canPlayClips ? 1 : 0.55)
            .accessibilityHint(isPlaying ? "Met la lecture en pause" : "Écoute cet extrait")

            if isSelected {
                ClipProgressView(player: player, url: library.fileURL(for: clip))
            }
        }
        .padding(.vertical, 6)
        .swipeActions(allowsFullSwipe: false) {
            Button("Supprimer", systemImage: "trash", role: .destructive) {
                if isSelected { player.stop() }
                library.delete([clip])
            }
        }
    }
}

private struct ClipProgressView: View {
    @ObservedObject var player: ClipPlayer
    let url: URL
    @State private var draftPosition: TimeInterval?
    @State private var waveform: [Float]?
    @State private var waveformUnavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            progress
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent {
                    Text(player.boost == 0 ? "Normal" : "+\(Int(player.boost)) dB")
                        .monospacedDigit()
                } label: {
                    Label("Amplification", systemImage: "speaker.wave.2")
                }
                .font(.subheadline)
                Slider(value: $player.boost, in: 0...18, step: 3) {
                    Text("Amplification de la lecture")
                }
                .tint(.indigo)
                .accessibilityValue(player.boost == 0 ? "Normal" : "Plus \(Int(player.boost)) décibels")
            }
        }
        .task(id: url) {
            waveform = nil
            waveformUnavailable = false
            do {
                let levels = try await ClipWaveform.load(from: url)
                try Task.checkCancellation()
                waveform = levels
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                waveformUnavailable = true
            }
        }
    }

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 0.15, paused: !player.isPlaying)) { _ in
            let position = draftPosition ?? player.position
            VStack(spacing: 2) {
                if let waveform {
                    waveformChart(waveform, position: position)
                } else if waveformUnavailable {
                    Text("Graphique sonore indisponible")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView("Analyse de l’extrait…")
                        .font(.caption)
                        .frame(height: 56)
                }
                Slider(
                    value: Binding(
                        get: { draftPosition ?? player.position },
                        set: { value in
                            if draftPosition != nil {
                                draftPosition = value
                            } else {
                                player.seek(to: value)
                            }
                        }
                    ),
                    in: 0...max(0.01, player.duration),
                    onEditingChanged: { editing in
                        if editing {
                            draftPosition = player.position
                        } else if let draftPosition {
                            player.seek(to: draftPosition)
                            self.draftPosition = nil
                        }
                    }
                ) {
                    Text("Position de lecture")
                }
                .tint(.indigo)
                .accessibilityValue(position.clockText)

                HStack {
                    Text(position.clockText)
                    Spacer()
                    Text(player.duration.clockText)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
        }
    }

    private func waveformChart(_ levels: [Float], position: TimeInterval) -> some View {
        Canvas { context, size in
            let progress = min(1, max(0, position / max(0.01, player.duration)))
            let playhead = size.width * progress
            let spacing = size.width / CGFloat(levels.count)
            for (index, level) in levels.enumerated() {
                let x = (CGFloat(index) + 0.5) * spacing
                let height = max(2, size.height * 0.84 * CGFloat(level))
                let rect = CGRect(x: x - spacing * 0.34, y: (size.height - height) / 2, width: spacing * 0.68, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: spacing * 0.34),
                    with: .color(x <= playhead ? .indigo : .secondary.opacity(0.48))
                )
            }
            let x = min(size.width - 1, max(1, playhead))
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(.indigo), lineWidth: 2)
        }
        .frame(height: 56)
        .accessibilityHidden(true)
    }
}
