import SwiftUI

struct NightView: View {
    @EnvironmentObject private var recorder: SleepRecorder

    private var listeningSince: Date? {
        if case let .listening(date) = recorder.state { return date }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    hero
                    if recorder.state.isListening { listeningCard }
                    if recorder.state.isListening && recorder.speechAnalysisUnavailable {
                        Label("La détection de parole est indisponible. La détection des bruits continue.", systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                    }
                    statusCopy
                    Button(action: recorder.toggle) {
                        Label(
                            recorder.state.isListening ? "Terminer la nuit" : "Démarrer la nuit",
                            systemImage: recorder.state.isListening ? "stop.fill" : "moon.fill"
                        )
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(recorder.state.isListening ? .red : .indigo)
                    .disabled(recorder.state == .requestingPermission)

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Fonctionnement", systemImage: "lock.shield")
                            .font(.headline)
                        Text("L’app conserve les passages où elle détecte de la parole ou un bruit notable. L’analyse et les extraits restent sur cet iPhone.")
                            .foregroundStyle(.secondary)
                        Label("Placez l’iPhone près du lit, écran verrouillable et si possible branché.", systemImage: "powerplug.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("NuitClair")
        }
    }

    private var hero: some View {
        VStack(spacing: 12) {
            Image(systemName: recorder.state.isListening ? "waveform.circle.fill" : "moon.stars.fill")
                .font(.system(size: 72))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(recorder.state.isListening ? .mint : .indigo)
                .accessibilityHidden(true)
            Text(recorder.state.isListening ? "À l’écoute" : "Prêt pour la nuit")
                .font(.title.bold())
            Text(recorder.state.isListening ? "Les sons significatifs seront isolés automatiquement." : "Un seul geste pour commencer.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .background(
            LinearGradient(colors: [.indigo.opacity(0.18), .cyan.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28)
        )
    }

    private var listeningCard: some View {
        VStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    listeningStatus.fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    elapsedTime
                }
                VStack(alignment: .leading, spacing: 6) {
                    listeningStatus
                    elapsedTime
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            MeterView(value: recorder.liveDecibels)
            HStack {
                Text("Niveau actuel")
                Spacer()
                Text("\(Int(recorder.liveDecibels)) dBFS")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private var listeningStatus: some View {
        Label(
            recorder.isCapturingClip ? "Extrait en cours" : "Surveillance silencieuse",
            systemImage: recorder.isCapturingClip ? "record.circle.fill" : "ear.fill"
        )
        .foregroundStyle(recorder.isCapturingClip ? .red : .primary)
    }

    @ViewBuilder private var elapsedTime: some View {
        if let listeningSince {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(context.date.timeIntervalSince(listeningSince).clockText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var statusCopy: some View {
        switch recorder.state {
        case .unavailable(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .requestingPermission:
            ProgressView("Autorisation du microphone…")
                .frame(maxWidth: .infinity, alignment: .leading)
        case .ready, .listening:
            EmptyView()
        }
    }
}

private struct MeterView: View {
    let value: Double

    private var normalized: Double { min(1, max(0.03, (value + 70) / 55)) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(LinearGradient(colors: [.mint, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * normalized)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

