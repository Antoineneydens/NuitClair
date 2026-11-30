import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var recorder: SleepRecorder

    var body: some View {
        NavigationStack {
            Form {
                Section("Détection") {
                    Picker("Sensibilité", selection: $recorder.sensitivity) {
                        ForEach(Sensitivity.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(sensitivityDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("La détection de parole est active à chaque niveau de sensibilité.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Durée des extraits") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Après le dernier son")
                            Spacer()
                            Text("\(Int(recorder.tailDuration)) s")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $recorder.tailDuration, in: 10...40, step: 5) {
                            Text("Durée après le dernier son")
                        }
                    }
                    Text("Chaque extrait s’arrête aussi au bout de 45 secondes pour éviter les enregistrements trop longs.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("À savoir") {
                    Label("Les extraits sont stockés uniquement sur cet iPhone.", systemImage: "lock.fill")
                    Label("L’analyse détecte des passages parlés et des bruits. Elle ne détermine pas qui parle.", systemImage: "waveform.path.ecg")
                    Label("Pour de meilleurs résultats, laissez le téléphone branché et microphone dégagé.", systemImage: "powerplug.fill")
                }
            }
            .navigationTitle("Réglages")
        }
    }

    private var sensitivityDescription: String {
        switch recorder.sensitivity {
        case .calm: "Pour une pièce bruyante : conserve moins d’extraits."
        case .balanced: "Le réglage conseillé pour commencer."
        case .sensitive: "Détecte les sons légers ; peut créer davantage d’extraits."
        }
    }
}

