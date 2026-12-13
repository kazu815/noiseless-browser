import SwiftUI
import AVFoundation

@main
struct NoiselessApp: App {
    @StateObject private var store = BrowserStore()

    init() {
        // Mix with other apps' audio (games, music) instead of interrupting
        // it, and keep playing in the background. Whether the *other* app
        // also allows mixing depends on that app; this is our half.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default,
                                 options: [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP])
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
