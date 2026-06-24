import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            NightView()
                .tabItem { Label("Cette nuit", systemImage: "moon.stars.fill") }
            ClipsView()
                .tabItem { Label("Extraits", systemImage: "waveform") }
            SettingsView()
                .tabItem { Label("Réglages", systemImage: "slider.horizontal.3") }
        }
        .tint(.indigo)
    }
}

