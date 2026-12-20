//
//  ContentView.swift
//  Birdbrain
//
//  Created by Sabih Usman on 12/19/26.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            Tab("Listen", systemImage: "waveform") { ListenView() }
            Tab("Sightings", systemImage: "binoculars") { SightingsView() }
            Tab("Map", systemImage: "map") { MapTabView() }
            Tab("Settings", systemImage: "gear") { SettingsView() }
        }
        .modelContainer(SightingStore.container)
    }
}

#Preview {
    ContentView()
}
