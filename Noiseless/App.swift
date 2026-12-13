import SwiftUI
import AVFoundation
import UIKit

@main
struct NoiselessApp: App {
    @StateObject private var store = BrowserStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Self.configureAudioSession()
        // Re-assert the mixing session after interruptions (calls, other
        // apps grabbing audio) and route changes, so YouTube audio can
        // keep playing alongside games/other apps instead of staying
        // deactivated after the first interruption.
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification,
                           object: nil, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Self.configureAudioSession()
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification,
                           object: nil, queue: .main) { _ in
            Self.configureAudioSession()
        }
    }

    /// Mix with other apps' audio (games, music) instead of interrupting
    /// it, and keep playing in the background (UIBackgroundModes: audio).
    /// Note the honest limit: WKWebView media runs in a separate process
    /// and the *other* app must also allow mixing; if a game forcibly
    /// interrupts audio, no browser setting can override that.
    static func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default,
                                 options: [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP])
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onChange(of: scenePhase) { phase in
                    // Coming back / going to background: make sure the
                    // session is still active so playback can continue.
                    if phase == .active || phase == .background {
                        Self.configureAudioSession()
                    }
                }
        }
    }
}
