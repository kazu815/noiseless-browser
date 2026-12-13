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
      if (/(^|\\.)youtube\\.com$/.test(location.hostname)) return;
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
        var els = document.querySelectorAll('body > a, body > div, body > iframe, body > ins, a[target="_blank"]');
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
        setTimeout(function() { scheduled = false; sweep(); }, 900);
      }
      new MutationObserver(schedule).observe(document.documentElement, {childList: true, subtree: true});
      setInterval(function(){ if (!document.hidden) sweep(); }, 6000);
      sweep();
    })();
    """

    /// YouTube (web) ad handling: auto-skip, mute + fast-forward unskippable
    /// ads, close overlay ads. Best effort; YouTube changes markup often.
    static let youtubeGuard = """
    (function() {
      if (window.__noiselessYT) return;
      window.__noiselessYT = true;
      if (!/youtube\\./.test(location.hostname)) return;
      var wasMuted = null;
      var counted = false;
      var hiding = false;
      function report() {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:1, kind:'youtube'}); } catch(e) {}
      }
      function hideAppPromo() {
        try {
          document.querySelectorAll('ytm-app-promo, .app-promo, ytm-mealbar-promo-renderer').forEach(function(el) {
            el.style.setProperty('display', 'none', 'important');
          });
          var candidates = document.querySelectorAll('a, button, [role="button"]');
          candidates.forEach(function(el) {
            var t = (el.textContent || '').trim();
            if (t === 'アプリを開く' || t === 'Open app' || t === 'Open App') {
              var r = el.getBoundingClientRect();
              if (r.width > 0 && r.width < 260 && r.height > 0 && r.height < 80) {
                el.style.setProperty('display', 'none', 'important');
              }
            }
          });
        } catch(e) {}
      }
      function check() {
        try {
          hideAppPromo();
          var player = document.querySelector('.html5-video-player');
          var video = document.querySelector('video');
          if (!player || !video) return;
          var adShowing = player.classList.contains('ad-showing') ||
            !!document.querySelector('.ytp-ad-player-overlay, .ytp-ad-module .ytp-ad-text, .ytp-ad-skip-button, .ytp-skip-ad-button');
          var skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern');
          if (skip) { skip.click(); }
          var close = document.querySelector('.ytp-ad-overlay-close-button');
          if (close) { close.click(); }
          if (adShowing) {
            if (wasMuted === null) { wasMuted = video.muted; }
            video.muted = true;
            // Never show the ad picture: black out the video surface
            // until the ad is gone, and jump to its end when possible.
            if (!hiding) {
              hiding = true;
              video.style.setProperty('opacity', '0', 'important');
              player.style.setProperty('background', '#000', 'important');
            }
            if (isFinite(video.duration) && video.duration > 0 &&
                video.currentTime < video.duration - 0.2) {
              try { video.currentTime = video.duration - 0.05; } catch(e) {}
            }
            if (video.playbackRate < 8) video.playbackRate = 16;
            if (!counted) { counted = true; report(); }
          } else {
            if (hiding) {
              hiding = false;
              video.style.removeProperty('opacity');
            }
            if (wasMuted !== null) {
              video.muted = wasMuted;
              if (video.playbackRate > 2) video.playbackRate = 1;
              wasMuted = null;
            }
            counted = false;
          }
        } catch(e) {}
      }
      // Class changes on the player signal ad start/end immediately;
      // a slow interval is only a safety net.
      var obs = new MutationObserver(check);
      function watch() {
        var player = document.querySelector('.html5-video-player');
        if (player) {
          obs.observe(player, {attributes: true, attributeFilter: ['class']});
          check();
        } else {
          setTimeout(watch, 500);
        }
      }
      watch();
      setInterval(function(){ if (!document.hidden) check(); }, 700);
    })();
    """

    /// Reports whether any media element is currently playing with sound,
    /// so the tab bar can show a note indicator.
    static let mediaWatcher = """
    (function() {
      if (window.__noiselessMedia) return;
      window.__noiselessMedia = true;
      var last = null;
      function update() {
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
      }
      ['play','playing','pause','ended','emptied'].forEach(function(ev) {
        document.addEventListener(ev, update, true);
      });
    })();
    """

    /// Hides native-ad "PR" cards (e.g. Game8): a small badge whose exact
    /// text is PR / 広告 / Sponsored etc., plus the article-style card
    /// around it. Conservative: only hides a bounded card that contains
    /// an image and a link, never a whole list or page section.
    static let prCardGuard = """
    (function() {
      if (window.__noiselessPR) return;
      window.__noiselessPR = true;
      if (/(^|\\.)youtube\\.com$/.test(location.hostname)) return;
      var LABELS = ['PR', '広告', 'スポンサー', 'Sponsored', 'SPONSORED',
                    'プロモーション', 'タイアップ', 'AD', 'Ads'];
      function report(n) {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:n, kind:'pr'}); } catch(e) {}
      }
      function isBadge(el) {
        if (!el || el.children.length > 0) return false;
        var raw = el.textContent || '';
        if (raw.length > 12) return false;
        var t = raw.trim();
        if (LABELS.indexOf(t) === -1) return false;
        var r = el.getBoundingClientRect();
        return r.width > 0 && r.width < 90 && r.height > 0 && r.height < 40;
      }
      function cardFor(badge) {
        var vw = window.innerWidth || 390;
        var node = badge.parentElement;
        var best = null;
        for (var depth = 0; depth < 7 && node && node !== document.body; depth++) {
          var r = node.getBoundingClientRect();
          var hasImg = !!node.querySelector('img');
          var hasLink = !!node.querySelector('a[href]');
          var textLen = (node.textContent || '').trim().length;
          if (hasImg && hasLink && r.width >= vw * 0.45 &&
              r.height >= 50 && r.height <= 440 && textLen <= 320) {
            best = node;
          }
          // Stop climbing once the container is clearly a list/section:
          // much taller than a card, or holding several images.
          if (r.height > 520 || node.querySelectorAll('img').length > 3) break;
          node = node.parentElement;
        }
        return best;
      }
      function sweep() {
        var count = 0;
        var els = document.querySelectorAll('span, small, em, i, b, strong, label');
        els.forEach(function(el) {
          try {
            if (!isBadge(el)) return;
            var card = cardFor(el);
            if (card && card.style.display !== 'none') {
              card.style.setProperty('display', 'none', 'important');
              count++;
            }
          } catch(e) {}
        });
        // Class/id based native-ad markers with word boundaries, so
        // "price"/"profile" etc. are not caught.
        document.querySelectorAll('[class*="sponsored"], [class*="pr-card"], [class*="native-ad"], [data-sponsored], [data-pr]').forEach(function(el) {
          try {
            var r = el.getBoundingClientRect();
            if (r.height > 0 && r.height <= 520 && r.width < window.innerWidth * 0.98 && el.style.display !== 'none') {
              el.style.setProperty('display', 'none', 'important');
              count++;
            }
          } catch(e) {}
        });
        if (count > 0) report(count);
      }
      var scheduled = false;
      function schedule() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(function() { scheduled = false; sweep(); }, 900);
      }
      new MutationObserver(schedule).observe(document.documentElement, {childList: true, subtree: true});
      setInterval(function(){ if (!document.hidden) sweep(); }, 6000);
      sweep();
    })();
    """

    /// Runs in the PAGE world (no native bridge is exposed there).
    /// While split-screen is on (window.__noiselessSplit, set by native
    /// code), element fullscreen is faked with CSS fixed positioning,
    /// which fills the WKWebView — i.e. exactly the split pane — instead
    /// of taking over the whole screen via native fullscreen.
    static let fullscreenGuard = """
    (function() {
      if (window.__noiselessFS) return;
      window.__noiselessFS = true;
      var fakeEl = null;
      var saved = null;
      var wasPlaying = false;
      var origReq = Element.prototype.requestFullscreen;
      var origWebkitReq = Element.prototype.webkitRequestFullscreen;
      var origExit = document.exitFullscreen;
      var origWebkitExit = document.webkitExitFullscreen;
      var origVideoEnter = HTMLVideoElement.prototype.webkitEnterFullscreen;

      // Inline playback is the root fix: without playsinline, iOS
      // hijacks the play button into native fullscreen (even in split
      // view) and pauses the video when that fullscreen exits.
      function makeInline(root) {
        try {
          var vids = (root && root.querySelectorAll) ? root.querySelectorAll('video') : [];
          vids.forEach(function(v) {
            v.setAttribute('playsinline', '');
            v.setAttribute('webkit-playsinline', '');
            if (!v.__noiselessInline) {
              v.__noiselessInline = true;
              v.addEventListener('play', function() { wasPlaying = true; });
              v.addEventListener('pause', function() {
                // A pause caused by native fullscreen exit is undone in
                // the webkitendfullscreen handler below.
                if (!document.webkitFullscreenElement) wasPlaying = false;
              });
              v.addEventListener('webkitendfullscreen', function() {
                if (wasPlaying && v.paused) {
                  setTimeout(function() { v.play().catch(function(){}); }, 60);
                }
              });
            }
          });
        } catch(e) {}
      }
      window.__noiselessApplySplit = function() { makeInline(document); };
      document.addEventListener('DOMContentLoaded', function() { makeInline(document); });
      makeInline(document);
      var inlineObs = new MutationObserver(function(muts) {
        for (var i = 0; i < muts.length; i++) {
          if (muts[i].addedNodes.length) { makeInline(document); break; }
        }
      });
      function startInlineObs() {
        if (document.documentElement) {
          inlineObs.observe(document.documentElement, {childList: true, subtree: true});
        } else { setTimeout(startInlineObs, 100); }
      }
      startInlineObs();

      function enter(el) {
        if (fakeEl === el) return;
        exit();
        fakeEl = el;
        saved = el.getAttribute('style');
        var st = el.style;
        st.setProperty('position', 'fixed', 'important');
        st.setProperty('top', '0', 'important');
        st.setProperty('left', '0', 'important');
        st.setProperty('right', '0', 'important');
        st.setProperty('bottom', '0', 'important');
        st.setProperty('width', '100%', 'important');
        st.setProperty('height', '100%', 'important');
        st.setProperty('max-width', 'none', 'important');
        st.setProperty('max-height', 'none', 'important');
        st.setProperty('margin', '0', 'important');
        st.setProperty('background', '#000', 'important');
        st.setProperty('z-index', '2147483647', 'important');
        var v = el.tagName === 'VIDEO' ? el : el.querySelector('video');
        if (v) {
          v.style.setProperty('width', '100%', 'important');
          v.style.setProperty('height', '100%', 'important');
        }
        try { document.dispatchEvent(new Event('fullscreenchange')); } catch(e) {}
        try { document.dispatchEvent(new Event('webkitfullscreenchange')); } catch(e) {}
      }
      function exit() {
        if (!fakeEl) return;
        var v = fakeEl.tagName === 'VIDEO' ? fakeEl : fakeEl.querySelector('video');
        var resume = v && wasPlaying && v.paused;
        if (saved === null) fakeEl.removeAttribute('style');
        else fakeEl.setAttribute('style', saved);
        fakeEl = null; saved = null;
        try { document.dispatchEvent(new Event('fullscreenchange')); } catch(e) {}
        try { document.dispatchEvent(new Event('webkitfullscreenchange')); } catch(e) {}
        if (resume) setTimeout(function() { v.play().catch(function(){}); }, 60);
      }
      // Do NOT shadow document.fullscreenElement with a getter that
      // returns null outside split view: players (YouTube) read it to
      // decide whether the fullscreen button should enter or exit, and
      // a permanently-null value made the button dead. Only report the
      // fake element while a fake (split-pane) fullscreen is active.
      try {
        var nativeDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'fullscreenElement');
        Object.defineProperty(document, 'fullscreenElement', {
          configurable: true,
          get: function() {
            if (fakeEl) return fakeEl;
            if (nativeDesc && nativeDesc.get) return nativeDesc.get.call(document);
            return null;
          }
        });
      } catch(e) {}
      function nativeVideoFullscreen(el) {
        var v = (el && el.tagName === 'VIDEO') ? el
          : (el && el.querySelector ? el.querySelector('video') : null)
          || document.querySelector('video');
        if (v && origVideoEnter) { origVideoEnter.call(v); return true; }
        return false;
      }
      Element.prototype.requestFullscreen = function() {
        if (window.__noiselessSplit) { enter(this); return Promise.resolve(); }
        if (origReq) {
          try { return origReq.apply(this, arguments); }
          catch(e) { nativeVideoFullscreen(this); return Promise.resolve(); }
        }
        nativeVideoFullscreen(this);
        return Promise.resolve();
      };
      if (origWebkitReq) {
        Element.prototype.webkitRequestFullscreen = function() {
          if (window.__noiselessSplit) { enter(this); return; }
          try { return origWebkitReq.apply(this, arguments); }
          catch(e) { nativeVideoFullscreen(this); }
        };
      }
      if (origVideoEnter) {
        HTMLVideoElement.prototype.webkitEnterFullscreen = function() {
          if (window.__noiselessSplit) {
            enter(this.closest('.html5-video-player') || this.parentElement || this);
            return;
          }
          return origVideoEnter.apply(this, arguments);
        };
      }
      document.exitFullscreen = function() {
        if (fakeEl) { exit(); return Promise.resolve(); }
        return origExit ? origExit.apply(document, arguments) : Promise.resolve();
      };
      if (origWebkitExit) {
        document.webkitExitFullscreen = function() {
          if (fakeEl) { exit(); return; }
          return origWebkitExit.apply(document, arguments);
        };
      }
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
