import Foundation
import SwiftUI
import UIKit
import WebKit

struct Bookmark: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var url: String
}

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var url: String
    var date: Date
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckduckgo = "DuckDuckGo"
    case google = "Google"
    case bing = "Bing"
    var id: String { rawValue }

    func searchURL(query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        switch self {
        case .duckduckgo: return URL(string: "https://duckduckgo.com/?q=\(encoded)")
        case .google: return URL(string: "https://www.google.com/search?q=\(encoded)")
        case .bing: return URL(string: "https://www.bing.com/search?q=\(encoded)")
        }
    }
}

/// Forwards script messages to its pane. Created before the WKWebView so
/// scripts and rules can be installed on the configuration up front.
final class PaneMessageHandler: NSObject, WKScriptMessageHandler {
    weak var pane: WebPane?
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        pane?.handleScriptMessage(message)
    }
}

/// One web page surface. A tab owns one pane, or two when split.
final class WebPane: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let isPrivate: Bool
    let webView: WKWebView

    @Published var title: String = "新しいタブ"
    @Published var urlString: String = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var estimatedProgress: Double = 0
    @Published var isPlayingAudio = false
    @Published var shieldOn = true
    @Published var zoom: Double = 1.0
    @Published var textScale: Int = 100
    @Published var desktopSite = false
    @Published var isTranslated = false
    @Published var playbackRate: Double = 1.0
    @Published var errorMessage: String?

    var onBlocked: ((Int) -> Void)?
    var onNavigate: ((String, String) -> Void)?   // url, title
    var onExternalURL: ((URL) -> Void)?
    var onDownload: ((String) -> Void)?
    var onJSAlert: ((String, @escaping () -> Void) -> Void)?
    var onJSConfirm: ((String, @escaping (Bool) -> Void) -> Void)?

    private var observations: [NSKeyValueObservation] = []

    private let messageHandler = PaneMessageHandler()

    /// Installs every user script. Split state is baked into a tiny
    /// document-start script so a page that navigates *while* split
    /// already knows it is in a pane before the user can tap the
    /// fullscreen button (previously the flag only arrived at
    /// didFinish, and split fullscreen silently went native / failed).
    /// Reinstalling on split toggle only affects future documents;
    /// the live document is updated by pushSplitFlagToPage().
    static func installUserScripts(on controller: WKUserContentController,
                                   split: Bool) {
        controller.removeAllUserScripts()
        for source in [Scripts.overlayGuard, Scripts.youtubeGuard,
                       Scripts.mediaWatcher, Scripts.prCardGuard,
                       Scripts.popupGuard, Scripts.xGuard] {
            controller.addUserScript(WKUserScript(
                source: source,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }
        controller.addUserScript(WKUserScript(
            source: "window.__noiselessSplit = \(split ? "true" : "false");",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        // Page-world script (no message handler is exposed there) so
        // requestFullscreen can be kept inside the split pane.
        controller.addUserScript(WKUserScript(
            source: Scripts.fullscreenGuard,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        // Page-world window.open blocker (pop-under ads). No native
        // bridge is exposed in the page world.
        controller.addUserScript(WKUserScript(
            source: Scripts.windowOpenGuard,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        ))
    }

    /// Set when the WebContent process died while this pane was not
    /// on screen; the pane reloads when it becomes visible instead of
    /// every background tab reloading at once.
    var needsReloadOnVisible = false
    private var lastRecoveryReload: Date?
    private var lastXLoginRedirect: Date?

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        // Real element fullscreen (YouTube's button): without this,
        // WKWebView reports fullscreen as unavailable on iPhone.
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if isPrivate {
            config.websiteDataStore = .nonPersistent()
        }
        let controller = config.userContentController
        controller.add(messageHandler, contentWorld: .defaultClient, name: "noiseless")
        Self.installUserScripts(on: controller, split: false)
        if let list = AdBlockManager.shared.compiledList {
            controller.add(list)
        }
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        messageHandler.pane = self

        webView.navigationDelegate = self
        webView.uiDelegate = self
        updateUserAgent()
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.keyboardDismissMode = .interactive
        // The container already sits below the tab/address bars, so the
        // scroll view must not add its own safe-area inset. A changing
        // adjustedContentInset across split start/stop shifted the page
        // (and its touch targets) by the inset amount.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero

        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    if let title = view.title, !title.isEmpty {
                        self?.title = title
                    }
                }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.urlString = view.url?.absoluteString ?? ""
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                DispatchQueue.main.async { self?.isLoading = view.isLoading }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                // Throttle: publishing every KVO tick re-renders the
                // whole SwiftUI tree and makes split view feel sluggish.
                let value = view.estimatedProgress
                DispatchQueue.main.async {
                    guard let strongSelf = self else { return }
                    if abs(strongSelf.estimatedProgress - value) > 0.03 || value >= 1 {
                        strongSelf.estimatedProgress = value
                    }
                }
            },
        ]
    }

    deinit {
        observations.forEach { $0.invalidate() }
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "noiseless", contentWorld: .defaultClient)
    }

    var currentURL: URL? { webView.url }
    var host: String { webView.url?.host ?? "" }
    var isStartPage: Bool {
        let url = webView.url
        return url == nil || url?.absoluteString == "about:blank"
    }

    func load(_ url: URL) {
        errorMessage = nil
        isTranslated = false
        webView.load(URLRequest(url: url))
    }

    func applyShield() {
        let controller = webView.configuration.userContentController
        if shieldOn, let list = AdBlockManager.shared.compiledList {
            controller.add(list)
        } else if let list = AdBlockManager.shared.compiledList {
            controller.remove(list)
        }
    }

    /// True while this pane is one half of a split tab.
    private(set) var inSplitLayout = false

    /// Video-heavy sites keep zoom 1.0 in split view; shrinking the
    /// player makes controls hard to tap and can break layouts.
    private var splitZoomExcluded: Bool {
        let h = host.lowercased()
        return ["youtube.com", "youtu.be", "nicovideo.jp", "twitch.tv",
                "netflix.com", "abema.tv", "tver.jp"].contains {
            h == $0 || h.hasSuffix("." + $0)
        }
    }

    /// Split start/stop must NEVER reload the page or swap the user
    /// agent: that restarted YouTube videos from the beginning and
    /// produced broken desktop layouts. The only adjustment is
    /// pageZoom (applied live, no reload), which widens the layout
    /// viewport in CSS pixels so a short pane feels less crushed.
    func setSplitLayout(_ on: Bool) {
        guard inSplitLayout != on else { return }
        inSplitLayout = on
        applyZoom()
        Self.installUserScripts(
            on: webView.configuration.userContentController, split: on)
        pushSplitFlagToPage()
    }

    /// Reconcile every piece of geometry that can drift across split
    /// start/stop, tab switches and foreground returns: transforms,
    /// bounds origin, scroll insets/offset, pinch zoom, pageZoom, and
    /// (via JS) leftover fake-fullscreen styles + a resize event so
    /// the page recomputes its layout for the real pane size. This is
    /// the fix for YouTube's layout and touch positions being wildly
    /// offset after unsplitting. It never reloads and never scrolls
    /// the page back to the top.
    func normalizeLayout() {
        let scrollView = webView.scrollView
        webView.transform = .identity
        scrollView.transform = .identity
        if webView.bounds.origin != .zero {
            webView.bounds.origin = .zero
        }
        scrollView.contentInsetAdjustmentBehavior = .never
        if scrollView.contentInset != .zero {
            scrollView.contentInset = .zero
        }
        if scrollView.scrollIndicatorInsets != .zero {
            scrollView.scrollIndicatorInsets = .zero
        }
        // A leftover pinch zoom scales rendering but not the layout
        // viewport, which reads as "touch position is shifted".
        if abs(scrollView.zoomScale - 1) > 0.01 {
            scrollView.setZoomScale(1, animated: false)
        }
        // Clamp an out-of-range offset (can happen when the pane
        // shrinks/grows) without otherwise moving the scroll position.
        let maxX = max(scrollView.contentSize.width - scrollView.bounds.width, 0)
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        let clamped = CGPoint(
            x: min(max(scrollView.contentOffset.x, 0), maxX),
            y: min(max(scrollView.contentOffset.y, 0), maxY)
        )
        if clamped != scrollView.contentOffset, scrollView.contentSize != .zero {
            scrollView.contentOffset = clamped
        }
        applyZoom()
        pushSplitFlagToPage()
        webView.evaluateJavaScript(
            Scripts.layoutReset, in: nil, in: .page, completionHandler: nil)
    }

    /// Reload after a WebContent process death / unrecoverable stall,
    /// at most once per cooldown so a crashing page cannot loop.
    /// For YouTube watch pages the current time is carried over as
    /// &t= so the video resumes near where it froze.
    func recoveryReload(videoTime: Double = 0, force: Bool = false) {
        guard let url = webView.url,
              url.scheme == "http" || url.scheme == "https" else { return }
        // Stall reloads are limited to once a minute; a dead
        // WebContent process (force) may reload sooner, since reload
        // is the only way back, but still not in a tight crash loop.
        let cooldown: TimeInterval = force ? 10 : 60
        if let last = lastRecoveryReload,
           Date().timeIntervalSince(last) < cooldown {
            return
        }
        lastRecoveryReload = Date()
        needsReloadOnVisible = false
        errorMessage = nil
        if videoTime > 5, host.contains("youtube."),
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = (components.queryItems ?? []).filter { $0.name != "t" }
            items.append(URLQueryItem(name: "t", value: String(Int(videoTime))))
            components.queryItems = items
            if let resumed = components.url {
                webView.load(URLRequest(url: resumed))
                return
            }
        }
        webView.reload()
    }

    /// Gentle foreground recovery: ask the page whether its video is
    /// playing / resumed / stalled, and only if it is still stalled a
    /// few seconds later fall back to a (cooldown-limited) reload.
    /// Resuming here is once-per-foreground, never a loop, so it
    /// cannot recreate the alternating-stop fight between panes.
    func recoverMediaAfterForeground() {
        guard !isStartPage else { return }
        normalizeLayout()
        webView.evaluateJavaScript(
            Scripts.mediaRecoveryProbe, in: nil, in: .defaultClient
        ) { [weak self] result in
            guard let strongSelf = self,
                  let value = (try? result.get()) as? String else { return }
            let parts = value.split(separator: "|")
            let state = parts.first.map(String.init) ?? ""
            let time = parts.count > 1 ? Double(parts[1]) ?? 0 : 0
            guard state == "stalled" || state == "error" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let strongSelf = self, strongSelf.webView.window != nil
                else { return }
                strongSelf.webView.evaluateJavaScript(
                    Scripts.mediaRecoveryProbe, in: nil, in: .defaultClient
                ) { [weak self] second in
                    guard let strongSelf = self,
                          let value2 = (try? second.get()) as? String else { return }
                    let state2 = value2.split(separator: "|").first.map(String.init) ?? ""
                    if state2 == "stalled" || state2 == "error" {
                        strongSelf.recoveryReload(videoTime: time)
                    }
                }
            }
        }
    }

    /// Called when this pane becomes the visible one again.
    func paneBecameVisible() {
        if needsReloadOnVisible {
            recoveryReload()
        } else {
            normalizeLayout()
        }
    }

    private func pushSplitFlagToPage() {
        webView.evaluateJavaScript(
            "window.__noiselessSplit = \(inSplitLayout ? "true" : "false");" +
            "if (window.__noiselessApplySplit) window.__noiselessApplySplit();",
            in: nil, in: .page, completionHandler: nil
        )
    }

    /// Current-Safari user agent. Leaving customUserAgent nil makes
    /// WKWebView send a UA without the Safari token, which Google and
    /// many sites treat as an ancient browser (old Google layout,
    /// missing images, vertical-text fallbacks).
    private func updateUserAgent() {
        if desktopSite {
            webView.customUserAgent =
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
            return
        }
        let os = UIDevice.current.systemVersion
        let osUnderscored = os.replacingOccurrences(of: ".", with: "_")
        let major = os.split(separator: ".").first.map(String.init) ?? "26"
        if UIDevice.current.userInterfaceIdiom == .pad {
            webView.customUserAgent =
                "Mozilla/5.0 (iPad; CPU OS \(osUnderscored) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
        } else {
            webView.customUserAgent =
                "Mozilla/5.0 (iPhone; CPU iPhone OS \(osUnderscored) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
        }
    }

    /// Playback speed up to 5x. Stored on the document element so the
    /// injected guards (isolated world) and this call (page world)
    /// agree, and re-applied after navigation / video changes.
    func setPlaybackRate(_ rate: Double) {
        playbackRate = min(max(rate, 0.25), 5.0)
        applyPlaybackRate()
    }

    func applyPlaybackRate() {
        let js = """
        (function() {
          var rate = \(playbackRate);
          try { document.documentElement.dataset.noiselessRate = String(rate); } catch(e) {}
          document.querySelectorAll('video, audio').forEach(function(m) {
            try { m.playbackRate = rate; } catch(e) {}
          });
          return rate;
        })()
        """
        webView.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
    }

    func applyZoom() {
        // Normal and split display use pageZoom 1.0 (times the user's
        // own zoom): the old split shrink (0.8) distorted responsive
        // layouts and made elements overlap / fall off the left edge.
        var factor = 1.0
        if desktopSite {
            // Fit wide desktop layouts into the phone width instead of
            // letting the left edge fall off-screen.
            factor = 0.62
        }
        webView.pageZoom = CGFloat(zoom * factor)
    }

    func applyTextScale() {
        webView.evaluateJavaScript(
            Scripts.textSizeAdjust(percent: textScale),
            in: nil, in: .defaultClient, completionHandler: nil
        )
    }

    /// Start Picture-in-Picture for the page's main video. WebKit allows
    /// PiP (allowsPictureInPictureMediaPlayback), but YouTube's own UI
    /// does not expose a button in the mobile web player, so we trigger
    /// the presentation mode directly.
    func startPictureInPicture() {
        let js = """
        (function() {
          var v = document.querySelector('video');
          if (!v) return 'novideo';
          try {
            if (v.webkitSetPresentationMode) {
              v.webkitSetPresentationMode('picture-in-picture');
              return 'webkit';
            }
          } catch(e) {}
          try {
            if (document.pictureInPictureEnabled && v.requestPictureInPicture) {
              v.requestPictureInPicture();
              return 'standard';
            }
          } catch(e) {}
          return 'unsupported';
        })()
        """
        webView.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
    }

    func applyDesktopSite() {
        updateUserAgent()
        applyZoom()
        webView.reload()
    }
}

// MARK: - Script messages (isolated world only)

extension WebPane {
    func handleScriptMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        DispatchQueue.main.async { [weak self] in
            switch type {
            case "blocked":
                let count = body["count"] as? Int ?? 1
                self?.onBlocked?(count)
            case "media":
                self?.isPlayingAudio = body["playing"] as? Bool ?? false
            case "stalled":
                // Video stuck buffering for 25s+ (watchdog in
                // mediaWatcher). Reload only if on screen; the
                // cooldown in recoveryReload prevents loops.
                guard let strongSelf = self,
                      strongSelf.webView.window != nil else { return }
                let time = (body["time"] as? NSNumber)?.doubleValue ?? 0
                strongSelf.recoveryReload(videoTime: time)
            default:
                break
            }
        }
    }
}

// MARK: - Navigation policy / security

extension WebPane: WKNavigationDelegate {
    private static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
        "utm_id", "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid",
        "igshid", "twclid", "ttclid", "yclid", "_ga", "pk_campaign",
        "pk_kwd", "vero_id", "wickedid", "oly_anon_id", "oly_enc_id",
    ]

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()

        // New-window / pop-under attempts: never spawn a surprise tab.
        if navigationAction.targetFrame == nil {
            if navigationAction.navigationType == .linkActivated,
               scheme == "http" || scheme == "https" {
                // A genuine tapped link that wanted a new tab opens here instead.
                decisionHandler(.cancel)
                load(Self.upgradedToHTTPS(url))
            } else {
                onBlocked?(1)
                decisionHandler(.cancel)
            }
            return
        }

        switch scheme {
        case "http", "https":
            // X logged-out wall: a *redirect* (not a tapped link) into
            // the login flow goes to /explore instead, where the
            // timeline is readable behind the (hidden) login modal.
            // A tapped login link is honoured so signing in stays
            // possible, and a cooldown prevents a redirect loop if X
            // insists on bouncing /explore back to login.
            if navigationAction.targetFrame?.isMainFrame == true,
               navigationAction.navigationType != .linkActivated,
               let host = url.host?.lowercased(),
               host == "x.com" || host.hasSuffix(".x.com") ||
               host == "twitter.com" || host.hasSuffix(".twitter.com"),
               url.path.contains("/i/flow/login") || url.path == "/login" {
                let cooledDown = lastXLoginRedirect.map {
                    Date().timeIntervalSince($0) > 15
                } ?? true
                if cooledDown, let explore = URL(string: "https://x.com/explore") {
                    lastXLoginRedirect = Date()
                    decisionHandler(.cancel)
                    load(explore)
                    return
                }
            }
            // Strip tracking parameters on main-frame navigations.
            if navigationAction.targetFrame?.isMainFrame == true,
               let cleaned = Self.strippingTrackingParams(url), cleaned != url {
                decisionHandler(.cancel)
                load(Self.upgradedToHTTPS(cleaned))
                return
            }
            // Force HTTPS.
            if scheme == "http", url.host != "localhost", url.host != "127.0.0.1" {
                decisionHandler(.cancel)
                load(Self.upgradedToHTTPS(url))
                return
            }
            decisionHandler(.allow)
        case "about", "blob", "data":
            decisionHandler(.allow)
        default:
            // tel:, itms-apps:, custom app schemes: never auto-open.
            decisionHandler(.cancel)
            onExternalURL?(url)
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if !navigationResponse.canShowMIMEType {
            // Downloads are never opened automatically.
            decisionHandler(.cancel)
            let name = navigationResponse.response.suggestedFilename
                ?? navigationResponse.response.url?.lastPathComponent
                ?? "ファイル"
            onDownload?(name)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Certificate errors are blocked, not click-through-able.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            var error: CFError?
            let valid = SecTrustEvaluateWithError(trust, &error)
            if !valid {
                completionHandler(.cancelAuthenticationChallenge, nil)
                DispatchQueue.main.async { [weak self] in
                    self?.errorMessage = "証明書を確認できないため、接続をブロックしました。"
                }
                return
            }
        }
        completionHandler(.performDefaultHandling, nil)
    }

    /// The WebContent process died (memory pressure, long background
    /// stay): the page would otherwise sit on a frozen / forever-
    /// loading surface. Reload if visible, otherwise defer until the
    /// pane is shown again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DispatchQueue.main.async { [weak self] in
            guard let strongSelf = self, !strongSelf.isStartPage else { return }
            if webView.window != nil {
                strongSelf.recoveryReload(force: true)
            } else {
                strongSelf.needsReloadOnVisible = true
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        needsReloadOnVisible = false
        applyZoom()
        if playbackRate != 1.0 { applyPlaybackRate() }
        pushSplitFlagToPage()
        if textScale != 100 { applyTextScale() }
        if !isPrivate, let url = webView.url,
           url.scheme == "http" || url.scheme == "https" {
            onNavigate?(url.absoluteString, title)
        }
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let nsError = error as NSError
        // Ignore cancellations caused by our own policy redirects.
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.errorMessage = error.localizedDescription
        }
    }

    static func upgradedToHTTPS(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.scheme = "https"
        return components.url ?? url
    }

    static func strippingTrackingParams(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty else { return nil }
        let kept = items.filter { !trackingParams.contains($0.name.lowercased()) }
        guard kept.count != items.count else { return nil }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.url
    }
}

// MARK: - UI delegate

extension WebPane: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Popups are handled (and usually blocked) in decidePolicyFor.
        return nil
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        if let handler = onJSAlert {
            handler(message, completionHandler)
        } else {
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        if let handler = onJSConfirm {
            handler(message, completionHandler)
        } else {
            completionHandler(false)
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        completionHandler(nil)
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Default deny; the system prompt asks the user per site.
        decisionHandler(.prompt)
    }
}

/// A tab: one pane, or a split pair treated as a single tab.
final class BrowserTab: ObservableObject, Identifiable {
    let id = UUID()
    @Published var primary: WebPane
    @Published var secondary: WebPane?
    @Published var splitRatio: Double = 0.45

    init(isPrivate: Bool) {
        self.primary = WebPane(isPrivate: isPrivate)
    }

    /// Wrap an existing pane (split close / displaced pane) without
    /// recreating its WKWebView.
    init(pane: WebPane) {
        self.primary = pane
    }

    var isSplit: Bool { secondary != nil }
    var isPrivate: Bool { panes.contains(where: { $0.isPrivate }) }
    var panes: [WebPane] {
        if let secondary = secondary { return [primary, secondary] }
        return [primary]
    }
}

final class BrowserStore: ObservableObject {
    @Published var tabs: [BrowserTab] = []
    @Published var activeTabID: UUID?
    @Published var focusedPaneID: UUID?
    @Published var blockedToday: Int = 0
    @Published var bookmarks: [Bookmark] = []
    @Published var history: [HistoryEntry] = []
    @Published var alertMessage: String?
    @Published var pendingExternalURL: URL?
    @Published var jsConfirm: (message: String, completion: (Bool) -> Void)?

    @AppStorage("themeID") var themeID: String = "mint"
    @AppStorage("searchEngine") var searchEngineRaw: String = SearchEngine.google.rawValue
    @AppStorage("globalShield") var globalShield: Bool = true
    @AppStorage("classroomButtonEnabled") var classroomButtonEnabled: Bool = true

    var theme: ThemePreset { Themes.preset(id: themeID) }
    var searchEngine: SearchEngine {
        SearchEngine(rawValue: searchEngineRaw) ?? .google
    }
    var activeTab: BrowserTab? {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs.first
    }
    var focusedPane: WebPane? {
        guard let tab = activeTab else { return nil }
        return tab.panes.first(where: { $0.id == focusedPaneID }) ?? tab.primary
    }

    private let defaults = UserDefaults.standard

    init() {
        loadPersisted()
        // One-time migration: default search engine is Google now,
        // including for installs that stored the old DuckDuckGo default.
        if !defaults.bool(forKey: "searchEngineGoogleMigrated") {
            searchEngineRaw = SearchEngine.google.rawValue
            defaults.set(true, forKey: "searchEngineGoogleMigrated")
        }
        let tab = makeTab(isPrivate: false)
        tabs = [tab]
        activeTabID = tab.id
        focusedPaneID = tab.primary.id
        AdBlockManager.shared.onReady = { [weak self] in
            self?.tabs.forEach { $0.panes.forEach { $0.applyShield() } }
        }
        AdBlockManager.shared.compileIfNeeded()
    }

    // MARK: Tab management

    private func wire(_ pane: WebPane) {
        pane.shieldOn = globalShield
        pane.onBlocked = { [weak self] count in
            DispatchQueue.main.async { self?.blockedToday += count }
        }
        pane.onNavigate = { [weak self] url, title in
            self?.recordHistory(url: url, title: title)
        }
        pane.onExternalURL = { [weak self] url in
            DispatchQueue.main.async { self?.pendingExternalURL = url }
        }
        pane.onDownload = { [weak self] name in
            DispatchQueue.main.async {
                self?.alertMessage = "ダウンロードをブロックしました: \(name)\n安全のため、ファイルは自動で開きません。"
            }
        }
        pane.onJSAlert = { [weak self] message, completion in
            DispatchQueue.main.async {
                self?.alertMessage = message
                completion()
            }
        }
        pane.onJSConfirm = { [weak self] message, completion in
            DispatchQueue.main.async {
                self?.jsConfirm = (message, completion)
            }
        }
    }

    private func makeTab(isPrivate: Bool) -> BrowserTab {
        let tab = BrowserTab(isPrivate: isPrivate)
        wire(tab.primary)
        return tab
    }

    func newTab(isPrivate: Bool = false, url: URL? = nil) {
        let tab = makeTab(isPrivate: isPrivate)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            tabs.append(tab)
            activeTabID = tab.id
            focusedPaneID = tab.primary.id
        }
        if let url = url { tab.primary.load(url) }
    }

    func closeTab(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            tabs.remove(at: index)
            if tabs.isEmpty {
                let fresh = makeTab(isPrivate: false)
                tabs = [fresh]
                activeTabID = fresh.id
                focusedPaneID = fresh.primary.id
            } else if activeTabID == tab.id {
                let next = tabs[min(index, tabs.count - 1)]
                activeTabID = next.id
                focusedPaneID = next.primary.id
            }
        }
        activeTab?.panes.forEach { $0.paneBecameVisible() }
    }

    func selectTab(_ tab: BrowserTab) {
        guard activeTabID != tab.id else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            activeTabID = tab.id
            if focusedPaneID == nil || !tab.panes.contains(where: { $0.id == focusedPaneID }) {
                focusedPaneID = tab.primary.id
            }
        }
        // A pane whose process died in the background reloads now;
        // otherwise geometry is reconciled for its new frame.
        tab.panes.forEach { $0.paneBecameVisible() }
    }

    // MARK: Split
    //
    // Split is created ONLY by long-press-dragging an inactive tab
    // onto the top/bottom half of the content (no split button), and
    // closed by keeping the focused pane full-screen while the other
    // pane moves into the tab bar right next to the current tab.
    // Pane / WKWebView objects are moved, never recreated or
    // reloaded, so playback and page state survive both operations.

    enum SplitDropPosition {
        case top, bottom
    }

    /// Whether this tab can be drag-split into the active tab:
    /// it must be inactive and single-pane (a split tab is already a
    /// pair; dragging it would have to break the pair apart).
    func canDragSplit(_ tab: BrowserTab) -> Bool {
        tab.id != activeTab?.id && !tab.isSplit
    }

    func splitWith(draggedTab: BrowserTab, position: SplitDropPosition) {
        guard let active = activeTab,
              canDragSplit(draggedTab),
              let draggedIndex = tabs.firstIndex(where: { $0.id == draggedTab.id })
        else { return }
        let draggedPane = draggedTab.primary
        // If the active tab is already split, the pane on the drop
        // side is displaced into its own tab next to the active tab
        // (same rule as closing a split) instead of being discarded.
        var displaced: WebPane?
        if active.isSplit {
            displaced = position == .top ? active.primary : active.secondary
        }
        let staying: WebPane
        if let secondary = active.secondary {
            staying = position == .top ? secondary : active.primary
        } else {
            staying = active.primary
        }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            tabs.remove(at: draggedIndex)
            if let displaced = displaced {
                displaced.setSplitLayout(false)
                let displacedTab = BrowserTab(pane: displaced)
                if let activeIndex = tabs.firstIndex(where: { $0.id == active.id }) {
                    tabs.insert(displacedTab, at: activeIndex + 1)
                } else {
                    tabs.append(displacedTab)
                }
            }
            switch position {
            case .top:
                active.primary = draggedPane
                active.secondary = staying
            case .bottom:
                active.primary = staying
                active.secondary = draggedPane
            }
            focusedPaneID = draggedPane.id
        }
        draggedPane.setSplitLayout(true)
        staying.setSplitLayout(true)
        active.objectWillChange.send()
        objectWillChange.send()
        scheduleNormalize([draggedPane, staying])
    }

    func swapPanes() {
        guard let tab = activeTab, let secondary = tab.secondary else { return }
        // Exchange pane objects; the container animates the same
        // WKWebViews to each other's frames, so nothing reloads and
        // playback continues.
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            tab.secondary = tab.primary
            tab.primary = secondary
        }
        tab.objectWillChange.send()
        objectWillChange.send()
        scheduleNormalize(tab.panes)
    }

    /// Close the split keeping `pane` full-screen; the other pane
    /// becomes a normal tab immediately to the right of this one in
    /// the tab bar (animated insertion), keeping its page alive.
    func closeSplit(keeping pane: WebPane) {
        guard let tab = activeTab, tab.isSplit,
              tab.panes.contains(where: { $0.id == pane.id }),
              let other = tab.panes.first(where: { $0.id != pane.id })
        else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            tab.primary = pane
            tab.secondary = nil
            focusedPaneID = pane.id
            let otherTab = BrowserTab(pane: other)
            if let index = tabs.firstIndex(where: { $0.id == tab.id }) {
                tabs.insert(otherTab, at: index + 1)
            } else {
                tabs.append(otherTab)
            }
        }
        pane.setSplitLayout(false)
        other.setSplitLayout(false)
        tab.objectWillChange.send()
        objectWillChange.send()
        scheduleNormalize([pane])
    }

    func closeSplitKeepingFocused() {
        guard let pane = focusedPane else { return }
        closeSplit(keeping: pane)
    }

    /// Geometry reconciliation after the split animation settles
    /// (plus once immediately, so the first frame is already sane).
    private func scheduleNormalize(_ panes: [WebPane]) {
        panes.forEach { $0.normalizeLayout() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            panes.forEach { $0.normalizeLayout() }
        }
    }

    // MARK: Foreground / background

    private var backgroundedAt: Date?

    func handleBackground() {
        backgroundedAt = Date()
    }

    /// Returning to the app: reconcile layout and gently recover
    /// media in the visible tab only (recovering every tab at once
    /// would restart the audio fight between panes/tabs).
    func handleForeground() {
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        guard let tab = activeTab else { return }
        if away > 2 {
            tab.panes.forEach { $0.recoverMediaAfterForeground() }
        } else {
            tab.panes.forEach { $0.normalizeLayout() }
        }
    }

    // MARK: Navigation input

    func openInput(_ input: String, in pane: WebPane) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let url = Self.url(from: trimmed) {
            pane.load(url)
        } else if let url = searchEngine.searchURL(query: trimmed) {
            pane.load(url)
        }
    }

    static func url(from input: String) -> URL? {
        if input.contains("://"), let url = URL(string: input) {
            return url
        }
        // Looks like a domain (contains a dot, no spaces).
        if !input.contains(" "), input.contains("."),
           let url = URL(string: "https://" + input),
           url.host?.contains(".") == true {
            return url
        }
        return nil
    }

    // MARK: Persistence

    private func recordHistory(url: String, title: String) {
        DispatchQueue.main.async { [weak self] in
            guard let strongSelf = self else { return }
            strongSelf.history.removeAll(where: { $0.url == url })
            strongSelf.history.insert(
                HistoryEntry(title: title.isEmpty ? url : title, url: url, date: Date()),
                at: 0
            )
            if strongSelf.history.count > 300 {
                strongSelf.history = Array(strongSelf.history.prefix(300))
            }
            strongSelf.savePersisted()
        }
    }

    func toggleBookmark(for pane: WebPane) {
        guard let url = pane.currentURL?.absoluteString else { return }
        if let index = bookmarks.firstIndex(where: { $0.url == url }) {
            bookmarks.remove(at: index)
        } else {
            bookmarks.insert(Bookmark(title: pane.title, url: url), at: 0)
        }
        savePersisted()
    }

    func isBookmarked(_ pane: WebPane) -> Bool {
        guard let url = pane.currentURL?.absoluteString else { return false }
        return bookmarks.contains(where: { $0.url == url })
    }

    func clearHistory() {
        history = []
        savePersisted()
    }

    func clearWebsiteData() {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        WKWebsiteDataStore.default().removeData(
            ofTypes: types,
            modifiedSince: .distantPast,
            completionHandler: {}
        )
    }

    private func savePersisted() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            defaults.set(data, forKey: "bookmarks")
        }
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: "history")
        }
    }

    private func loadPersisted() {
        if let data = defaults.data(forKey: "bookmarks"),
           let decoded = try? JSONDecoder().decode([Bookmark].self, from: data) {
            bookmarks = decoded
        }
        if let data = defaults.data(forKey: "history"),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            history = decoded
        }
        // Per-site zoom memory
        if let data = defaults.data(forKey: "siteZoom"),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            siteZoom = decoded
        }
    }

    // MARK: Per-site zoom memory

    private(set) var siteZoom: [String: Double] = [:]

    func rememberZoom(_ zoom: Double, for host: String) {
        guard !host.isEmpty else { return }
        siteZoom[host] = zoom
        if let data = try? JSONEncoder().encode(siteZoom) {
            defaults.set(data, forKey: "siteZoom")
        }
    }

    func zoom(for host: String) -> Double {
        siteZoom[host] ?? 1.0
    }
}
