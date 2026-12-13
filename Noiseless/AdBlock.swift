import Foundation
import WebKit

/// Built-in ad / tracker / phishing domain list.
/// Deliberately conservative: well-known ad networks, trackers and
/// pop-under networks. Blocking happens in WebKit's networking layer
/// via WKContentRuleList, so pages cannot detect or bypass it easily.
enum AdBlockDomains {
    static let domains: [String] = [
        // Google ads / analytics
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "adservice.google.com", "pagead2.googlesyndication.com",
        "tpc.googlesyndication.com", "fundingchoicesmessages.google.com",
        // Amazon / major networks
        "amazon-adsystem.com", "adsystem.amazon.com", "aax.amazon-adsystem.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "adnxs.com", "adsrvr.org", "rubiconproject.com", "pubmatic.com",
        "openx.net", "smartadserver.com", "casalemedia.com", "contextweb.com",
        "bidswitch.net", "indexww.com", "sharethrough.com", "teads.tv",
        "spotxchange.com", "springserve.com", "yieldmo.com", "triplelift.com",
        "33across.com", "sovrn.com", "media.net", "mgid.com", "revcontent.com",
        "zergnet.com", "content.ad", "adblade.com", "popads.net",
        "popcash.net", "propellerads.com", "adsterra.com", "exoclick.com",
        "juicyads.com", "trafficjunky.net", "ero-advertising.com",
        "adcash.com", "hilltopads.net", "clickadu.com", "pushground.com",
        "richpush.co", "evadav.com", "galaksion.com", "ad-maven.com",
        // Japanese ad networks
        "i-mobile.co.jp", "ad-stir.com", "nend.net", "fluct.jp",
        "geniee.jp", "logly.co.jp", "zucks.co.jp", "microad.jp",
        "adingo.jp", "adlantis.jp", "adpath.jp", "adg.jp", "maio.jp",
        "five-corp.com", "app-adforce.jp", "adfurikun.jp", "vungle.com",
        "applovin.com", "unityads.unity3d.com", "chartboost.com",
        "inmobi.com", "mopub.com", "fyber.com", "ironsrc.com",
        "an.yandex.ru", "mc.yandex.ru",
        "ads.line.me", "smartnews-ads.com", "popin.cc", "fout.jp",
        // Social trackers
        "connect.facebook.net", "analytics.twitter.com",
        "ads-twitter.com", "static.ads-twitter.com", "snap.licdn.com",
        "px.ads.linkedin.com", "analytics.tiktok.com", "ads.tiktok.com",
        "business-api.tiktok.com", "ct.pinterest.com", "s.pinimg.com",
        "bat.bing.com", // Fingerprinting / data brokers
        "fingerprintjs.com", "fpjs.io", "iovation.com", "threatmetrix.com",
        "bluekai.com", "demdex.net", "krxd.net",
        "rlcdn.com", "agkn.com", "exelator.com", "mathtag.com",
        "turn.com", "simpli.fi", "adroll.com", "perfectaudience.com",
        "retargeter.com", "fetchback.com", "collect.igodigital.com",
        "exacttarget.com", "marketo.net", "mktoresp.com", "pardot.com",
        // Pop-under / redirect / shady
        "onclickads.net", "onclasrv.com", "onclickperformance.com",
        "popmyads.com", "popunder.net", "adspyglass.com", "clickaine.com",
        "admaven.com", "adnetworkperformance.com", "trafficstars.com",
        "trafficfactory.biz", "trafficshop.com", "trafficforce.com",
        "adnium.com", "adbuff.com", "adreactor.com", "adk2.com",
        "adkernel.com", "adservme.com", "adstargeting.com", "adskeeper.com",
        "adnow.com", "adxxx.com", "adglare.net", "adform.net",
        "adition.com", "admanmedia.com", "admedo.com", "admixer.net",
        "adpone.com", "adquick.com", "adsafeprotected.com", "adsco.re",
        "adscholars.com", "adserver.com", "adsfactor.net", "adshost2.com",
        "adskeeper.co.uk", "adsmogo.com", "adsnative.com", "adsonar.com",
        "adspirit.de", "adsty.com", "adtaily.com", "adtech.com",
        "adtelligent.com", "adthink.com", "adtraffic.com", "adtrue.com",
        "advancelocal.com", "advertserve.com", "adview.com", "advidi.com",
        "advinci.com", "advisormedia.cz", "adwords.com", "adx1.com",
        "adzerk.net", "adzip.co", "affiliatefuture.com", "affiliatly.com",
        // Crypto miners / malvertising staples
        "coinhive.com", "coinimp.com", "cryptoloot.pro", "minero.cc",
        "webminepool.com", "authedmine.com", "jsecoin.com", "mineralt.io",
        // URL shorteners frequently abused for pop-unders (main-frame nav is
        // still allowed by load-type rule below; subresources are blocked)
        "adf.ly", "shorte.st", "bc.vc", "ouo.io", "exe.io", "shrinkme.io",
        // Push / pop networks common on streaming sites (9anime-like)
        "monetag.com", "richads.com", "rollerads.com", "push.house",
        "notix.io",
    ]

    /// Cosmetic selectors: banners, sticky ads, cookie walls, popups.
    static let cosmeticSelectors: [String] = [
        "[id*='google_ads']", "[class*='adsbygoogle']", "ins.adsbygoogle",
        "[id^='div-gpt-ad']", "[class*='gpt-ad']", "[data-ad-slot]",
        "[data-ad-client]", "[aria-label='Advertisement']",
        "[aria-label='advertisement']", ".ad-banner", ".adBanner",
        ".banner-ad", ".bannerAd", ".ads-banner", ".advertisement",
        ".advertising", "#advertisement", "#ad-banner", "#banner-ad",
        ".sticky-ad", ".stickyAd", "#sticky-ad", ".floating-ad",
        ".popup-ad", "#popup-ad", ".popunder", ".ad-popup",
        ".cookie-banner", "#cookie-banner", ".cookie-consent",
        "#cookie-consent", ".cookie-notice", "#cookie-notice",
        ".cc-banner", ".cc-window", "#onetrust-banner-sdk",
        "#onetrust-consent-sdk", ".ot-sdk-container", "#CybotCookiebotDialog",
        ".qc-cmp2-container", "#qc-cmp2-container", ".didomi-popup-container",
        "#didomi-host", ".truste_box_overlay", "#truste-consent-track",
        ".fc-consent-root", ".fc-dialog-overlay", ".funding-choices",
        "[class*='cookie-consent']", "[id*='cookie-consent']",
        "[class*='cookie-banner']", "[id*='cookie-banner']",
        ".newsletter-popup", ".subscribe-popup", "#newsletter-popup",
        ".exit-intent-popup", ".modal-popup-ad", "[data-popup-ad]",
        "iframe[src*='doubleclick']", "iframe[src*='googlesyndication']",
        "iframe[src*='amazon-adsystem']", "iframe[id*='google_ads']",
        "iframe[name*='google_ads']", "iframe[src*='/ads/']",
        "iframe[src*='adnxs']", "iframe[src*='criteo']",
        ".ytp-ad-overlay-container", ".ytp-ad-image-overlay",
        ".ytp-ad-text-overlay", "ytd-ad-slot-renderer",
        "ytd-banner-promo-renderer", "ytd-in-feed-ad-layout-renderer",
        "ytd-promoted-sparkles-web-renderer", "ytd-display-ad-renderer",
        "ytd-companion-slot-renderer", "ytd-action-companion-ad-renderer",
        ".masthead-ad", "#masthead-ad", "tp-yt-paper-dialog[aria-label*='ad']",
        "[data-testid='placementTracking']", "[data-ad-preview]",
        ".sponsored-content", ".sponsored-post", "[data-sponsored]",
        "[class*='pr-card']", "[class*='native-ad']",
        ".pr-banner", "#pr-banner",
        ".promoted-tweet", "[data-promoted]", ".ad-container",
        "#ad-container", ".ad-wrapper", "#ad-wrapper", ".ad-slot",
        "#ad-slot", ".ad-unit", ".adunit", ".ads-container",
        "#ads-container", ".adbox", "#adbox",
        // Pop-under / fake-player layers on streaming sites
        "[class*='popunder']", "[id*='popunder']",
        "[class*='overlay-ad']", "[class*='ad-overlay']",
        "[class*='fake-player']", ".interstitial-ad",
        "iframe[src*='popads']", "iframe[src*='propellerads']",
        "iframe[src*='adsterra']", "iframe[src*='exoclick']",
        "iframe[src*='monetag']", "iframe[src*='onclickads']",
    ]
}

final class AdBlockManager {
    static let shared = AdBlockManager()
    private(set) var compiledList: WKContentRuleList?
    private var compiling = false
    var onReady: (() -> Void)?

    func compileIfNeeded() {
        guard compiledList == nil, !compiling else { return }
        compiling = true
        let json = Self.ruleListJSON()
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "noiseless.blocklist.v6",
            encodedContentRuleList: json
        ) { [weak self] list, error in
            DispatchQueue.main.async {
                self?.compiling = false
                if let list = list {
                    self?.compiledList = list
                    self?.onReady?()
                } else {
                    NSLog("Noiseless: content rule compile failed: %@",
                          String(describing: error))
                }
            }
        }
    }

    static func ruleListJSON() -> String {
        var rules: [[String: Any]] = []

        for domain in AdBlockDomains.domains {
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            // Block subresources from ad/tracker domains (third-party),
            // but do not block a main-frame navigation the user asked for.
            rules.append([
                "trigger": [
                    "url-filter": "^https?://([^/]*\\.)?\(escaped)([:/].*)?$",
                    "load-type": ["third-party"],
                ],
                "action": ["type": "block"],
            ])
            // Also block cookies from these domains in first-party context.
            rules.append([
                "trigger": [
                    "url-filter": "^https?://([^/]*\\.)?\(escaped)([:/].*)?$",
                ],
                "action": ["type": "block-cookies"],
            ])
        }

        // Cosmetic hiding, split into chunks so one bad selector cannot
        // invalidate everything (WebKit rejects a list with a bad selector).
        let selectors = AdBlockDomains.cosmeticSelectors
        let chunkSize = 20
        var index = 0
        while index < selectors.count {
            let chunk = Array(selectors[index..<min(index + chunkSize, selectors.count)])
            rules.append([
                "trigger": [
                    "url-filter": ".*",
                    "unless-domain": [
                        "*duckduckgo.com", "*google.com", "*google.co.jp",
                        "*bing.com", "*deepl.com",
                        "*wikipedia.org", "*youtube.com", "*youtu.be",
                    ],
                ],
                "action": [
                    "type": "css-display-none",
                    "selector": chunk.joined(separator: ", "),
                ],
            ])
            index += chunkSize
        }

        // YouTube-specific cosmetic hiding. The generic cosmetic rules
        // above exclude youtube.com (their broad selectors would break
        // the player layout), which also meant the YouTube selectors in
        // that list never applied there. This dedicated rule hides only
        // overlay / in-feed / companion ad slots on YouTube itself.
        // The ad module and skip button are intentionally not hidden:
        // Scripts.youtubeGuard needs them to auto-skip.
        rules.append([
            "trigger": [
                "url-filter": "^https?://([^/]*\\.)?(youtube\\.com|youtu\\.be)([:/].*)?$",
            ],
            "action": [
                "type": "css-display-none",
                "selector": [
                    ".ytp-ad-overlay-container", ".ytp-ad-image-overlay",
                    ".ytp-ad-text-overlay", ".ytp-ad-overlay-slot",
                    "ytd-ad-slot-renderer", "ytd-banner-promo-renderer",
                    "ytd-in-feed-ad-layout-renderer", "ytd-display-ad-renderer",
                    "ytd-companion-slot-renderer",
                    "ytd-action-companion-ad-renderer",
                    "ytd-promoted-sparkles-web-renderer",
                    "ytm-promoted-video-renderer", "ytm-companion-slot",
                    "ytm-promoted-sparkles-web-renderer", "ad-slot-renderer",
                    "#masthead-ad", ".masthead-ad",
                ].joined(separator: ", "),
            ],
        ])

        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
