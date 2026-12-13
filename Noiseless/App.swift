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
        // deactivated after the first interruption. Note: re-asserting
        // the session must NOT be paired with auto-resuming videos —
        // that combination made playback stutter in a loop whenever a
        // game sound effect interrupted audio (build-18).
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
    /// .playback + .mixWithOthers is the correct combination for a
    /// browser; .duckOthers is deliberately not used (it would lower
    /// the other app's volume). Honest limits: WKWebView media runs in
    /// a separate WebContent process per pane and iOS arbitrates a
    /// single media session, so two audible videos in two panes — or a
    /// game that forcibly interrupts audio — cannot be guaranteed to
    /// play simultaneously no matter what is set here. What this does
    /// guarantee is that we never fight the system with resume loops.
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
                    switch phase {
                    case .active:
                        Self.configureAudioSession()
                        // Layout reconcile + one gentle media recovery
                        // for the visible tab (stuck-loading fix).
                        store.handleForeground()
                    case .background:
                        store.handleBackground()
                        // Keep the session active so background audio
                        // (YouTube) continues.
                        Self.configureAudioSession()
                    default:
                        break
                    }
                }
        }
    }
}
