//
//  BirdbrainApp.swift
//  Birdbrain
//
//  Created by Sabih Usman on 12/19/26.
//

import SwiftUI

@main
struct BirdbrainApp: App {
    /// Portrait only while listening (#215).
    @UIApplicationDelegateAdaptor(PortraitLock.self) private var portraitLock

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
