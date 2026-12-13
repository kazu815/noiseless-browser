import Foundation

/// JavaScript injected into pages. All scripts run in WKContentWorld.defaultClient
/// (isolated from the page's own JavaScript), so a malicious page cannot reach
/// the native message handler. The DOM is shared, which is all we need.
enum Scripts {

    /// Removes transparent click-hijack overlays, fake close buttons and
    /// full-screen invisible links; reports how many it removed.
    static let overlayGuard = """
    (function() {
      if (window.__noiselessOverlayGuard) return;
      window.__noiselessOverlayGuard = true;
      var removed = 0;
      function report(n) {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:n, kind:'overlay'}); } catch(e) {}
      }
      function isTransparent(el) {
        var s = getComputedStyle(el);
        var bg = s.backgroundColor || '';
        var transparent = bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)' ||
          /rgba\\(\\d+,\\s*\\d+,\\s*\\d+,\\s*0(\\.\\d+)?\\)/.test(bg) && parseFloat(bg.split(',')[3]) < 0.08;
        return transparent || parseFloat(s.opacity) < 0.08;
      }
      function sweep() {
        var vw = window.innerWidth, vh = window.innerHeight;
        if (!vw || !vh) return;
        var els = document.querySelectorAll('a, div, iframe, ins');
        var count = 0;
        els.forEach(function(el) {
          try {
            var r = el.getBoundingClientRect();
            if (r.width < vw * 0.65 || r.height < vh * 0.55) return;
            var s = getComputedStyle(el);
            if (s.position !== 'fixed' && s.position !== 'absolute') return;
            var z = parseInt(s.zIndex, 10);
            if (isNaN(z) || z < 100) return;
            var tag = el.tagName.toLowerCase();
            var cls = (el.className && el.className.toString) ? el.className.toString().toLowerCase() : '';
            var id = (el.id || '').toLowerCase();
            var adLike = /ad|popup|popunder|overlay|banner|promo|interstitial/.test(cls + ' ' + id);
            var href = el.getAttribute && el.getAttribute('href');
            var crossLink = false;
            if (href) {
              try { crossLink = new URL(href, location.href).hostname !== location.hostname; } catch(e) {}
            }
            var hasAdFrame = !!el.querySelector && !!el.querySelector('iframe[src*="doubleclick"], iframe[src*="googlesyndication"], iframe[src*="adnxs"]');
            if ((isTransparent(el) && (crossLink || adLike || tag === 'a')) || hasAdFrame && adLike) {
              el.remove();
              count++;
            }
          } catch(e) {}
        });
        if (count > 0) { removed += count; report(count); }
      }
      var scheduled = false;
      function schedule() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(function() { scheduled = false; sweep(); }, 350);
      }
      new MutationObserver(schedule).observe(document.documentElement, {childList: true, subtree: true});
      setInterval(sweep, 2500);
      sweep();
    })();
    """

    /// YouTube (web) ad handling: auto-skip, mute + fast-forward unskippable
    /// ads, close overlay ads. Best effort; YouTube changes markup often.
    static let youtubeGuard = """
    (function() {
      if (window.__noiselessYT) return;
      window.__noiselessYT = true;
      var wasMuted = null;
      var counted = false;
      function report() {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:1, kind:'youtube'}); } catch(e) {}
      }
      setInterval(function() {
        try {
          if (!/youtube\\./.test(location.hostname)) return;
          var player = document.querySelector('.html5-video-player');
          var video = document.querySelector('video');
          if (!player || !video) return;
          var adShowing = player.classList.contains('ad-showing') ||
            !!document.querySelector('.ytp-ad-player-overlay, .ytp-ad-module .ytp-ad-text');
          var skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern');
          if (skip) { skip.click(); }
          var close = document.querySelector('.ytp-ad-overlay-close-button');
          if (close) { close.click(); }
          if (adShowing) {
            if (wasMuted === null) { wasMuted = video.muted; }
            video.muted = true;
            if (video.playbackRate < 8) video.playbackRate = 16;
            if (!counted) { counted = true; report(); }
          } else {
            if (wasMuted !== null) {
              video.muted = wasMuted;
              if (video.playbackRate > 2) video.playbackRate = 1;
              wasMuted = null;
            }
            counted = false;
          }
        } catch(e) {}
      }, 400);
    })();
    """

    /// Reports whether any media element is currently playing with sound,
    /// so the tab bar can show a note indicator.
    static let mediaWatcher = """
    (function() {
      if (window.__noiselessMedia) return;
      window.__noiselessMedia = true;
      var last = null;
      setInterval(function() {
        try {
          var playing = false;
          document.querySelectorAll('video, audio').forEach(function(m) {
            if (!m.paused && !m.ended && m.readyState > 2) playing = true;
          });
          if (playing !== last) {
            last = playing;
            window.webkit.messageHandlers.noiseless.postMessage({type:'media', playing: playing});
          }
        } catch(e) {}
      }, 1500);
    })();
    """

    /// Extract visible text nodes for translation. Returns a JSON string
    /// array via the evaluateJavaScript result.
    static let extractTextNodes = """
    (function() {
      var nodes = [];
      var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
        acceptNode: function(node) {
          var t = node.nodeValue;
          if (!t || !t.trim()) return NodeFilter.FILTER_REJECT;
          var p = node.parentElement;
          if (!p) return NodeFilter.FILTER_REJECT;
          var tag = p.tagName.toLowerCase();
          if (tag === 'script' || tag === 'style' || tag === 'noscript' || tag === 'textarea') return NodeFilter.FILTER_REJECT;
          var s = getComputedStyle(p);
          if (s.display === 'none' || s.visibility === 'hidden') return NodeFilter.FILTER_REJECT;
          return NodeFilter.FILTER_ACCEPT;
        }
      });
      var n;
      while ((n = walker.nextNode()) && nodes.length < 250) {
        nodes.push(n);
      }
      window.__noiselessNodes = nodes;
      window.__noiselessOriginal = nodes.map(function(x) { return x.nodeValue; });
      return JSON.stringify(nodes.map(function(x) { return x.nodeValue.trim(); }));
    })()
    """

    static func applyTranslations(_ translations: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: translations)) ?? Data("[]".utf8)
        let json = String(data: data, encoding: .utf8) ?? "[]"
        return """
        (function() {
          var texts = \(json);
          var nodes = window.__noiselessNodes || [];
          for (var i = 0; i < Math.min(nodes.length, texts.length); i++) {
            if (texts[i]) nodes[i].nodeValue = texts[i];
          }
          return nodes.length;
        })()
        """
    }

    static let restoreOriginalText = """
    (function() {
      var nodes = window.__noiselessNodes || [];
      var original = window.__noiselessOriginal || [];
      for (var i = 0; i < Math.min(nodes.length, original.length); i++) {
        nodes[i].nodeValue = original[i];
      }
      return nodes.length;
    })()
    """

    static let selectionText = """
    (function() {
      var s = window.getSelection();
      return s ? s.toString() : '';
    })()
    """

    static func textSizeAdjust(percent: Int) -> String {
        """
        (function() {
          document.documentElement.style.webkitTextSizeAdjust = '\(percent)%';
          return true;
        })()
        """
    }
}
