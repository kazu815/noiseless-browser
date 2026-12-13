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

    /// YouTube (web) ad handling: auto-skip the moment the skip button
    /// becomes usable, mute + black out + fast-forward / seek past
    /// unskippable ads, and hide overlay / in-feed ads with CSS only.
    /// DOM nodes are never removed: deleting player/module nodes is what
    /// used to break the player layout and kill the skip button itself.
    /// Best effort; YouTube serves ads from the same googlevideo hosts
    /// as the video, so network-level blocking cannot separate them and
    /// markup changes can still let an ad slip through briefly.
    static let youtubeGuard = """
    (function() {
      if (window.__noiselessYT) return;
      window.__noiselessYT = true;
      if (!/youtube\\./.test(location.hostname)) return;
      var wasMuted = null;
      var counted = false;
      var hiding = false;
      var lastSkipClick = 0;
      var adSince = 0;
      var hiddenVideo = null;
      var lastPromoScan = 0;
      function report() {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:1, kind:'youtube'}); } catch(e) {}
      }
      // Cosmetic hiding via an injected stylesheet (display:none only,
      // nothing is detached). The ad *module* is deliberately NOT hidden:
      // it contains the skip button we need to click.
      function injectStyle() {
        try {
          if (document.getElementById('noiseless-yt-style')) return;
          var st = document.createElement('style');
          st.id = 'noiseless-yt-style';
          st.textContent = [
            '.ytp-ad-overlay-container,.ytp-ad-image-overlay,.ytp-ad-text-overlay',
            ',.ytp-ad-overlay-slot,.ytp-ad-action-interstitial',
            ',ytd-ad-slot-renderer,ytd-banner-promo-renderer',
            ',ytd-in-feed-ad-layout-renderer,ytd-display-ad-renderer',
            ',ytd-companion-slot-renderer,ytd-action-companion-ad-renderer',
            ',ytd-promoted-sparkles-web-renderer,#masthead-ad,.masthead-ad',
            ',ytm-promoted-video-renderer,ytm-companion-slot',
            ',ytm-promoted-sparkles-web-renderer,ad-slot-renderer',
            ',ytm-mealbar-promo-renderer,ytm-app-promo,.app-promo',
            '{display:none !important;}'
          ].join('');
          (document.head || document.documentElement).appendChild(st);
        } catch(e) {}
      }
      function hideAppPromo() {
        try {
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
      function isUsable(el) {
        if (!el) return false;
        try {
          if (el.disabled) return false;
          var s = getComputedStyle(el);
          if (s.display === 'none' || s.visibility === 'hidden' ||
              parseFloat(s.opacity) === 0) return false;
          var r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        } catch(e) { return false; }
      }
      function findSkipButton(player) {
        var selectors = [
          '.ytp-skip-ad-button', '.ytp-ad-skip-button',
          '.ytp-ad-skip-button-modern', '.ytp-ad-skip-button-container button',
          'button.ytp-ad-skip-button-modern', '[class*="skip-ad"] button',
          'button[class*="skip"]'
        ];
        // Player scope only: a document-wide search for a generic
        // "skip" button could click unrelated page controls.
        if (!player) return null;
        for (var i = 0; i < selectors.length; i++) {
          var el = player.querySelector(selectors[i]);
          if (isUsable(el)) return el;
        }
        // Text fallback (markup churn): a small button inside the player
        // whose label is exactly a skip label, in any UI language we know.
        try {
          var scope = player || document;
          var btns = scope.querySelectorAll('button, [role="button"]');
          for (var j = 0; j < btns.length; j++) {
            var t = (btns[j].textContent || '').trim();
            var label = (btns[j].getAttribute('aria-label') || '').trim();
            if (/^(スキップ|広告をスキップ|Skip|Skip ad|Skip Ads|スキップする)$/i.test(t) ||
                /skip ad|広告をスキップ/i.test(label)) {
              if (isUsable(btns[j])) return btns[j];
            }
          }
        } catch(e) {}
        return null;
      }
      function clickSkip(skip) {
        var now = Date.now();
        if (now - lastSkipClick < 400) return;
        lastSkipClick = now;
        try { skip.click(); } catch(e) {}
        // Some player builds ignore a bare click() from an isolated
        // world; a full pointer sequence is the fallback. Firing both
        // is harmless: after the first one lands the button is gone.
        try {
          ['pointerdown','mousedown','pointerup','mouseup','click'].forEach(function(type) {
            skip.dispatchEvent(new MouseEvent(type, {bubbles: true, cancelable: true, view: window}));
          });
        } catch(e) {}
      }
      function adIsShowing(player) {
        try {
          if (!player) return false;
          if (player.classList.contains('ad-showing') ||
              player.classList.contains('ad-interrupting')) return true;
          if (document.querySelector(
            '.ytp-ad-player-overlay, .ytp-ad-player-overlay-instream-info,' +
            '.ytp-ad-duration-remaining, .ytp-ad-badge, .ytp-ad-preview-container,' +
            '.ytp-ad-skip-button, .ytp-skip-ad-button, .ytp-ad-skip-button-modern')) {
            return true;
          }
          var ads = player.querySelector('.video-ads');
          if (ads && ads.children.length > 0 &&
              ads.querySelector('.ytp-ad-module, .ytp-ad-player-overlay')) return true;
          var module = player.querySelector('.ytp-ad-module');
          if (module && module.children.length > 0 &&
              module.querySelector('.ytp-ad-text, .ytp-ad-skip-button,' +
                '.ytp-skip-ad-button, .ytp-ad-preview-text')) return true;
        } catch(e) {}
        return false;
      }
      function check() {
        try {
          injectStyle();
          if (Date.now() - lastPromoScan > 1500) {
            lastPromoScan = Date.now();
            hideAppPromo();
          }
          var player = document.querySelector('.html5-video-player');
          var video = document.querySelector('video');
          if (!player || !video) return;
          var adShowing = adIsShowing(player);
          var skip = adShowing ? findSkipButton(player) : null;
          if (skip) clickSkip(skip);
          var close = document.querySelector('.ytp-ad-overlay-close-button');
          if (close && isUsable(close)) { try { close.click(); } catch(e) {} }
          if (adShowing) {
            if (!adSince) adSince = Date.now();
            if (wasMuted === null) { wasMuted = video.muted; }
            video.muted = true;
            // Never show the ad picture: black out only the video
            // surface (controls / skip button stay visible & tappable).
            if (!hiding || hiddenVideo !== video) {
              hiding = true;
              hiddenVideo = video;
              video.style.setProperty('opacity', '0', 'important');
              player.style.setProperty('background', '#000', 'important');
            }
            // Jump to the end when the ad exposes a finite duration.
            // Only seek when we are not already near the end, so a
            // seek that the player rejects does not turn into a
            // buffering loop re-seeking every tick.
            if (isFinite(video.duration) && video.duration > 0 &&
                video.currentTime < video.duration - 0.35) {
              try { video.currentTime = video.duration - 0.05; } catch(e) {}
            }
            if (video.playbackRate < 8) {
              try { video.playbackRate = 16; } catch(e) {}
            }
            if (video.paused && !video.ended) {
              var pr = video.play();
              if (pr && pr.catch) pr.catch(function(){});
            }
            if (!counted) { counted = true; report(); }
          } else {
            adSince = 0;
            if (hiding) {
              hiding = false;
              if (hiddenVideo) hiddenVideo.style.removeProperty('opacity');
              hiddenVideo = null;
              video.style.removeProperty('opacity');
              player.style.removeProperty('background');
            }
            if (wasMuted !== null) {
              video.muted = wasMuted;
              wasMuted = null;
            }
            // Keep the user's chosen speed (up to 5x) after ads and
            // across video changes; do not stomp it back to 1x.
            var desired = parseFloat((document.documentElement.dataset || {}).noiselessRate || '1');
            if (isFinite(desired) && desired > 0 && Math.abs(video.playbackRate - desired) > 0.01) {
              try { video.playbackRate = desired; } catch(e) {}
            }
            counted = false;
          }
        } catch(e) {}
      }
      // React fast: player class changes signal ad start/end, DOM
      // insertions bring the skip button, and video events cover the
      // rest. A 250ms interval is only a safety net (the old 700ms
      // poll let skippable ads sit visible noticeably longer).
      var scheduled = false;
      function schedule() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(function() { scheduled = false; check(); }, 60);
      }
      var obs = new MutationObserver(schedule);
      function watch() {
        var player = document.querySelector('.html5-video-player');
        if (player) {
          obs.observe(player, {attributes: true, attributeFilter: ['class'],
                               childList: true, subtree: true});
          check();
        } else {
          setTimeout(watch, 400);
        }
      }
      watch();
      ['play','playing','loadedmetadata','durationchange'].forEach(function(ev) {
        document.addEventListener(ev, schedule, true);
      });
      setInterval(function(){ if (!document.hidden) check(); }, 250);
    })();
    """


    /// Reports whether any media element is currently playing, tracks
    /// playback *intent* (for foreground / stall recovery), and watches
    /// for a video that is stuck buffering forever.
    ///
    /// It deliberately does NOT auto-resume a paused video. The previous
    /// auto-resume guard caused the build-18 ping-pong: WebKit pauses
    /// pane A when pane B starts audio, the guard resumed A, which
    /// paused B, whose guard resumed B, and so on — and the same loop
    /// stuttered playback whenever a game's sound effect interrupted
    /// audio. Two WKWebViews run in separate WebContent processes and
    /// iOS gives the app a single media session, so simultaneous
    /// audible playback of two videos cannot be forced from JS; the
    /// honest behaviour is to let the most recent video keep playing
    /// and never fight the system. The only resumes left are narrow,
    /// bounded ones: after a fullscreen exit (fullscreenGuard) and
    /// once when returning to the foreground (native recovery).
    static let mediaWatcher = """
    (function() {
      if (window.__noiselessMedia) return;
      window.__noiselessMedia = true;
      var last = null;
      var lastUserTap = 0;
      document.addEventListener('touchstart', function(e) {
        try {
          if (e.target && e.target.closest &&
              e.target.closest('video, .html5-video-player, .ytp-chrome-bottom')) {
            lastUserTap = Date.now();
          }
        } catch(err) {}
      }, true);
      document.addEventListener('click', function(e) {
        try {
          if (e.target && e.target.closest &&
              e.target.closest('video, .html5-video-player, .ytp-play-button')) {
            lastUserTap = Date.now();
          }
        } catch(err) {}
      }, true);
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
      function watchMedia(m) {
        if (!m || m.__noiselessWatched) return;
        m.__noiselessWatched = true;
        m.__noiselessWantPlay = false;
        m.__noiselessLastTime = -1;
        m.__noiselessLastAdvance = Date.now();
        m.__noiselessStallKicked = 0;
        m.__noiselessStallReported = 0;
        m.addEventListener('play', function() {
          m.__noiselessWantPlay = true;
          m.__noiselessLastAdvance = Date.now();
          update();
        });
        m.addEventListener('ended', function() {
          m.__noiselessWantPlay = false;
          update();
        });
        m.addEventListener('pause', function() {
          update();
          // A pause right after the user tapped the player is
          // intentional: forget the intent so foreground recovery
          // does not restart a video the user stopped on purpose.
          // A system pause (other pane / other app / backgrounding)
          // keeps the intent, but nothing here resumes it — that is
          // what caused the alternating-stop loop.
          if (Date.now() - lastUserTap < 900) {
            m.__noiselessWantPlay = false;
          }
        });
      }
      function scan() {
        document.querySelectorAll('video, audio').forEach(watchMedia);
        update();
      }
      ['play','playing','pause','ended','emptied'].forEach(function(ev) {
        document.addEventListener(ev, function(e) {
          if (e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
            watchMedia(e.target);
          }
          update();
        }, true);
      });
      new MutationObserver(function() { scan(); })
        .observe(document.documentElement, {childList: true, subtree: true});
      // Stall watchdog: a video that claims to be playing but whose
      // clock has not advanced and that has no data (readyState <= 2)
      // for a long stretch is the "一生ロード中" state seen after
      // backgrounding. Kick it once gently; if it is still stuck,
      // ask native code to reload (with a cooldown there). Generous
      // thresholds so ordinary slow-network buffering is left alone.
      setInterval(function() {
        if (document.hidden) return;
        try {
          document.querySelectorAll('video').forEach(function(m) {
            watchMedia(m);
            var now = Date.now();
            if (m.currentTime !== m.__noiselessLastTime) {
              m.__noiselessLastTime = m.currentTime;
              m.__noiselessLastAdvance = now;
              return;
            }
            if (m.paused || m.ended || !m.__noiselessWantPlay ||
                m.readyState > 2) {
              // Not stalled right now: restart the stall clock so a
              // long intentional pause does not count as buffering.
              m.__noiselessLastAdvance = now;
              return;
            }
            var stuckFor = now - m.__noiselessLastAdvance;
            if (stuckFor > 10000 && now - m.__noiselessStallKicked > 15000) {
              m.__noiselessStallKicked = now;
              var pr = m.play();
              if (pr && pr.catch) pr.catch(function(){});
            }
            if (stuckFor > 25000 && now - m.__noiselessStallReported > 90000) {
              m.__noiselessStallReported = now;
              try {
                window.webkit.messageHandlers.noiseless.postMessage(
                  {type:'stalled', time: m.currentTime || 0});
              } catch(e) {}
            }
          });
        } catch(e) {}
      }, 4000);
      scan();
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
    /// While split-screen is on (window.__noiselessSplit, kept in sync
    /// by native code both live and via a document-start user script),
    /// element fullscreen is faked with CSS fixed positioning, which
    /// fills the WKWebView — i.e. exactly the split pane — instead of
    /// taking over the whole screen via native fullscreen.
    ///
    /// Reliability notes (split fullscreen kept failing):
    /// - YouTube's mobile player may use webkitSetPresentationMode
    ///   instead of requestFullscreen / webkitEnterFullscreen, so all
    ///   three entry points are intercepted.
    /// - A transformed/filtered ancestor becomes the containing block
    ///   for position:fixed descendants and overflow:hidden ancestors
    ///   clip them, so if the fixed box does not actually cover the
    ///   viewport the element is moved to <body> for the duration and
    ///   restored to its exact place on exit. Moving a playing video
    ///   node does not reload it.
    /// - document.fullscreenElement / webkitFullscreenElement report
    ///   the fake element while active, so the player's button toggles
    ///   exit instead of trying to enter again.
    static let fullscreenGuard = """
    (function() {
      if (window.__noiselessFS) return;
      window.__noiselessFS = true;
      var fakeEl = null;
      var savedStyle = null;
      var savedVideoStyle = undefined;
      var savedParent = null;
      var savedNext = null;
      var savedOverflow = null;
      var lastFullscreenExit = 0;
      var lastUserTap = 0;
      var origReq = Element.prototype.requestFullscreen;
      var origWebkitReq = Element.prototype.webkitRequestFullscreen;
      var origExit = document.exitFullscreen;
      var origWebkitExit = document.webkitExitFullscreen;
      var origVideoEnter = HTMLVideoElement.prototype.webkitEnterFullscreen;
      var origSetMode = HTMLVideoElement.prototype.webkitSetPresentationMode;

      document.addEventListener('touchstart', function() { lastUserTap = Date.now(); }, true);
      document.addEventListener('click', function() { lastUserTap = Date.now(); }, true);

      // Inline playback is the root fix for the play button hijacking
      // into native fullscreen (even in split view). It also tracks
      // playback intent per video for the narrow fullscreen-exit
      // resume below.
      function makeInline(root) {
        try {
          var vids = (root && root.querySelectorAll) ? root.querySelectorAll('video') : [];
          vids.forEach(function(v) {
            v.setAttribute('playsinline', '');
            v.setAttribute('webkit-playsinline', '');
            if (!v.__noiselessFSWatched) {
              v.__noiselessFSWatched = true;
              v.__noiselessWantPlay = false;
              v.addEventListener('play', function() { v.__noiselessWantPlay = true; });
              v.addEventListener('playing', function() { v.__noiselessWantPlay = true; });
              v.addEventListener('ended', function() { v.__noiselessWantPlay = false; });
              v.addEventListener('pause', function() {
                // Intentional pause: user tapped the player and no
                // fullscreen transition is in flight.
                var sinceExit = Date.now() - lastFullscreenExit;
                if (Date.now() - lastUserTap < 900 && sinceExit > 1500) {
                  v.__noiselessWantPlay = false;
                  return;
                }
                // Bounded resume, ONLY around a fullscreen exit (the
                // "解除すると一瞬止まる" pause). At most 3 tries in
                // 1.5s, then we accept the pause. This cannot turn
                // into the old alternating-stop loop because it is
                // not triggered by another pane/app starting audio.
                if (v.__noiselessWantPlay && !v.ended && !document.hidden &&
                    sinceExit < 1500) {
                  [60, 300, 700].forEach(function(delay) {
                    setTimeout(function() {
                      if (v.paused && v.__noiselessWantPlay && !v.ended &&
                          !document.hidden &&
                          Date.now() - lastFullscreenExit < 2000) {
                        var pr = v.play();
                        if (pr && pr.catch) pr.catch(function(){});
                      }
                    }, delay);
                  });
                }
              });
              v.addEventListener('webkitendfullscreen', function() {
                lastFullscreenExit = Date.now();
                if (v.__noiselessWantPlay && v.paused && !v.ended) {
                  [60, 300, 700].forEach(function(delay) {
                    setTimeout(function() {
                      if (v.paused && v.__noiselessWantPlay && !document.hidden) {
                        var pr = v.play();
                        if (pr && pr.catch) pr.catch(function(){});
                      }
                    }, delay);
                  });
                }
              });
            }
          });
        } catch(e) {}
      }
      window.__noiselessApplySplit = function() {
        makeInline(document);
        // Split turned off while a fake (pane) fullscreen was active:
        // restore the element instead of leaving it fixed/full-size,
        // which was one source of the broken layout after unsplitting.
        if (!window.__noiselessSplit && fakeEl) exitFake();
      };
      window.__noiselessExitFakeFullscreen = function() { if (fakeEl) exitFake(); };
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
      ['fullscreenchange','webkitfullscreenchange'].forEach(function(ev) {
        document.addEventListener(ev, function() {
          if (!document.fullscreenElement && !document.webkitFullscreenElement && !fakeEl) {
            lastFullscreenExit = Date.now();
          }
        }, true);
      });

      function playerContainer(el) {
        if (!el) return document.querySelector('.html5-video-player') || document.querySelector('video');
        if (el.tagName === 'VIDEO') {
          return el.closest('.html5-video-player') || el.parentElement || el;
        }
        return el;
      }
      function applyFakeStyles(el) {
        var st = el.style;
        st.setProperty('position', 'fixed', 'important');
        st.setProperty('top', '0', 'important');
        st.setProperty('left', '0', 'important');
        st.setProperty('right', '0', 'important');
        st.setProperty('bottom', '0', 'important');
        st.setProperty('width', '100vw', 'important');
        st.setProperty('height', '100vh', 'important');
        st.setProperty('max-width', 'none', 'important');
        st.setProperty('max-height', 'none', 'important');
        st.setProperty('margin', '0', 'important');
        st.setProperty('padding', '0', 'important');
        st.setProperty('background', '#000', 'important');
        st.setProperty('z-index', '2147483647', 'important');
        st.setProperty('transform', 'none', 'important');
        st.setProperty('clip-path', 'none', 'important');
        st.setProperty('opacity', '1', 'important');
        st.setProperty('visibility', 'visible', 'important');
        var v = el.tagName === 'VIDEO' ? el : el.querySelector('video');
        if (v && v !== el) {
          if (savedVideoStyle === undefined) savedVideoStyle = v.getAttribute('style');
          v.style.setProperty('width', '100%', 'important');
          v.style.setProperty('height', '100%', 'important');
          v.style.setProperty('left', '0', 'important');
          v.style.setProperty('top', '0', 'important');
        }
      }
      function fireChange(el) {
        try { document.dispatchEvent(new Event('fullscreenchange')); } catch(e) {}
        try { document.dispatchEvent(new Event('webkitfullscreenchange')); } catch(e) {}
        try { window.dispatchEvent(new Event('resize')); } catch(e) {}
      }
      function enterFake(rawEl) {
        var el = playerContainer(rawEl);
        if (!el) return;
        if (fakeEl === el) return;
        if (fakeEl) exitFake();
        fakeEl = el;
        savedStyle = el.getAttribute('style');
        savedVideoStyle = undefined;
        savedParent = null;
        savedNext = null;
        try {
          savedOverflow = {
            html: document.documentElement.style.overflow,
            body: document.body ? document.body.style.overflow : ''
          };
          document.documentElement.style.setProperty('overflow', 'hidden', 'important');
          if (document.body) document.body.style.setProperty('overflow', 'hidden', 'important');
        } catch(e) {}
        applyFakeStyles(el);
        // Verify the fixed box really covers the pane viewport. If a
        // transformed/clipping ancestor shrank or offset it, move the
        // element to <body> (restored exactly on exit).
        try {
          var r = el.getBoundingClientRect();
          var covers = Math.abs(r.left) <= 2 && Math.abs(r.top) <= 2 &&
            r.width >= window.innerWidth - 2 && r.height >= window.innerHeight - 2;
          if (!covers && document.body && el.parentElement !== document.body) {
            savedParent = el.parentElement;
            savedNext = el.nextSibling;
            document.body.appendChild(el);
            applyFakeStyles(el);
          }
        } catch(e) {}
        fireChange(el);
        // Players size themselves on resize; nudge once more after
        // layout settles.
        setTimeout(function() { try { window.dispatchEvent(new Event('resize')); } catch(e) {} }, 120);
      }
      function exitFake() {
        if (!fakeEl) return;
        var el = fakeEl;
        var v = el.tagName === 'VIDEO' ? el : el.querySelector('video');
        var resume = v && v.__noiselessWantPlay && v.paused && !v.ended;
        lastFullscreenExit = Date.now();
        fakeEl = null;
        if (savedStyle === null) el.removeAttribute('style');
        else el.setAttribute('style', savedStyle);
        if (v && v !== el && savedVideoStyle !== undefined) {
          if (savedVideoStyle === null) v.removeAttribute('style');
          else v.setAttribute('style', savedVideoStyle);
        }
        savedStyle = null;
        savedVideoStyle = undefined;
        try {
          if (savedOverflow) {
            document.documentElement.style.overflow = savedOverflow.html || '';
            if (document.body) document.body.style.overflow = savedOverflow.body || '';
            savedOverflow = null;
          }
        } catch(e) {}
        try {
          if (savedParent && savedParent.isConnected) {
            if (savedNext && savedNext.parentElement === savedParent) {
              savedParent.insertBefore(el, savedNext);
            } else {
              savedParent.appendChild(el);
            }
          } else if (savedParent && el.parentElement === document.body) {
            // The page navigated away while fake-fullscreen; do not
            // leave the orphaned player overlaying the new page.
            el.remove();
          }
        } catch(e) {}
        savedParent = null;
        savedNext = null;
        fireChange(el);
        setTimeout(function() { try { window.dispatchEvent(new Event('resize')); } catch(e) {} }, 120);
        if (resume) {
          [60, 300].forEach(function(delay) {
            setTimeout(function() {
              if (v.paused && v.__noiselessWantPlay && !document.hidden) {
                var pr = v.play();
                if (pr && pr.catch) pr.catch(function(){});
              }
            }, delay);
          });
        }
      }
      // Report the fake element only while fake fullscreen is active;
      // outside split view the native values pass through untouched
      // (shadowing them permanently made YouTube's button dead).
      try {
        var nativeFSDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'fullscreenElement');
        Object.defineProperty(document, 'fullscreenElement', {
          configurable: true,
          get: function() {
            if (fakeEl) return fakeEl;
            if (nativeFSDesc && nativeFSDesc.get) return nativeFSDesc.get.call(document);
            return null;
          }
        });
        var nativeWkDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'webkitFullscreenElement');
        Object.defineProperty(document, 'webkitFullscreenElement', {
          configurable: true,
          get: function() {
            if (fakeEl) return fakeEl;
            if (nativeWkDesc && nativeWkDesc.get) return nativeWkDesc.get.call(document);
            return null;
          }
        });
      } catch(e) {}
      // Players check fullscreenEnabled before even trying; WKWebView
      // on iPhone reports false, which made YouTube show
      // 「全画面表示は利用できません」 without calling anything.
      try {
        Object.defineProperty(document, 'fullscreenEnabled',
          { configurable: true, get: function() { return true; } });
        Object.defineProperty(document, 'webkitFullscreenEnabled',
          { configurable: true, get: function() { return true; } });
      } catch(e) {}
      function nativeVideoFullscreen(el) {
        var v = (el && el.tagName === 'VIDEO') ? el
          : (el && el.querySelector ? el.querySelector('video') : null)
          || document.querySelector('video');
        if (v && origVideoEnter) {
          try { origVideoEnter.call(v); return true; } catch(e) {}
        }
        if (v && origSetMode) {
          try { origSetMode.call(v, 'fullscreen'); return true; } catch(e) {}
        }
        return false;
      }
      Element.prototype.requestFullscreen = function() {
        if (window.__noiselessSplit) {
          // Toggle: a second request while fake-fullscreen is an exit.
          if (fakeEl && (fakeEl === this || fakeEl.contains(this) || this.contains(fakeEl))) {
            exitFake();
          } else {
            enterFake(this);
          }
          return Promise.resolve();
        }
        var el = this;
        // A video is present: native video fullscreen is the reliable
        // path on iPhone. Element fullscreen often returns a rejected
        // promise (not a throw), which players surface as
        // "fullscreen unavailable".
        var hasVideo = el.tagName === 'VIDEO' ||
          (el.querySelector && el.querySelector('video'));
        if (hasVideo && nativeVideoFullscreen(el)) return Promise.resolve();
        if (origReq) {
          try {
            var result = origReq.apply(el, arguments);
            if (result && result.catch) {
              return result.catch(function() { nativeVideoFullscreen(el); });
            }
            return result || Promise.resolve();
          } catch(e) { nativeVideoFullscreen(el); return Promise.resolve(); }
        }
        nativeVideoFullscreen(el);
        return Promise.resolve();
      };
      var webkitReq = function() {
        if (window.__noiselessSplit) {
          if (fakeEl && (fakeEl === this || fakeEl.contains(this) || this.contains(fakeEl))) {
            exitFake();
          } else {
            enterFake(this);
          }
          return;
        }
        if (nativeVideoFullscreen(this)) return;
        if (origWebkitReq) {
          try { return origWebkitReq.apply(this, arguments); } catch(e) {}
        }
      };
      Element.prototype.webkitRequestFullscreen = webkitReq;
      Element.prototype.webkitRequestFullScreen = webkitReq;
      if (origVideoEnter) {
        HTMLVideoElement.prototype.webkitEnterFullscreen = function() {
          if (window.__noiselessSplit) { enterFake(this); return; }
          return origVideoEnter.apply(this, arguments);
        };
      }
      // The presentation-mode API is what YouTube's mobile player
      // actually uses on iOS in many builds; without intercepting it,
      // split view still went native-fullscreen (or did nothing).
      if (origSetMode) {
        HTMLVideoElement.prototype.webkitSetPresentationMode = function(mode) {
          if (window.__noiselessSplit) {
            if (mode === 'fullscreen') { enterFake(this); return; }
            if (mode === 'inline' && fakeEl) { exitFake(); return; }
            // picture-in-picture passes through even in split view.
          } else if (mode === 'inline' && fakeEl) {
            exitFake();
            return;
          }
          return origSetMode.apply(this, arguments);
        };
      }
      try {
        var modeDesc = Object.getOwnPropertyDescriptor(
          HTMLVideoElement.prototype, 'webkitPresentationMode');
        if (modeDesc && modeDesc.get) {
          Object.defineProperty(HTMLVideoElement.prototype, 'webkitPresentationMode', {
            configurable: true,
            get: function() {
              if (fakeEl && (fakeEl === this || fakeEl.contains(this))) return 'fullscreen';
              return modeDesc.get.call(this);
            }
          });
        }
        var dispDesc = Object.getOwnPropertyDescriptor(
          HTMLVideoElement.prototype, 'webkitDisplayingFullscreen');
        if (dispDesc && dispDesc.get) {
          Object.defineProperty(HTMLVideoElement.prototype, 'webkitDisplayingFullscreen', {
            configurable: true,
            get: function() {
              if (fakeEl && (fakeEl === this || fakeEl.contains(this))) return true;
              return dispDesc.get.call(this);
            }
          });
        }
      } catch(e) {}
      document.exitFullscreen = function() {
        if (fakeEl) { exitFake(); return Promise.resolve(); }
        lastFullscreenExit = Date.now();
        return origExit ? origExit.apply(document, arguments) : Promise.resolve();
      };
      if (origWebkitExit) {
        document.webkitExitFullscreen = function() {
          if (fakeEl) { exitFake(); return; }
          lastFullscreenExit = Date.now();
          return origWebkitExit.apply(document, arguments);
        };
      }
    })();
    """

    /// Page-world window.open blocker: pop-under ad networks open
    /// windows from timers / click handlers. Returning a harmless
    /// stub keeps page scripts from crashing while nothing opens.
    /// Genuine target=_blank links are handled natively instead.
    static let windowOpenGuard = """
    (function() {
      if (window.__noiselessWinOpen) return;
      window.__noiselessWinOpen = true;
      var stub = {
        closed: true, focus: function(){}, blur: function(){},
        close: function(){}, postMessage: function(){},
        document: { write: function(){}, writeln: function(){}, close: function(){} },
        location: { href: 'about:blank' }
      };
      try {
        window.open = function() { return stub; };
      } catch(e) {}
    })();
    """

    /// Fake-dialog / pop-up ad removal for ad-heavy sites: age-check
    /// and fake-CAPTCHA overlays, full-screen cross-domain iframes and
    /// high-z fixed dialogs that link off-site. Real CAPTCHA providers
    /// (reCAPTCHA / hCaptcha / Turnstile) are never touched.
    static let popupGuard = """
    (function() {
      if (window.__noiselessPopup) return;
      window.__noiselessPopup = true;
      if (/(^|\\.)youtube\\.com$/.test(location.hostname)) return;
      function report(n) {
        try { window.webkit.messageHandlers.noiseless.postMessage({type:'blocked', count:n, kind:'popup'}); } catch(e) {}
      }
      var FAKE = /18歳|年齢確認|あと一歩|人間であることを確認|CAPTCHAにアクセス|許可をクリック|ウイルスに感染|当選しました|賞金|verify you are (a )?human|age verification|you (have )?won/i;
      var REAL_CAPTCHA = /google\\.com\\/recaptcha|recaptcha\\.net|hcaptcha\\.com|challenges\\.cloudflare\\.com|turnstile/i;
      function hasRealCaptcha(el) {
        try {
          var frames = el.querySelectorAll('iframe[src]');
          for (var i = 0; i < frames.length; i++) {
            if (REAL_CAPTCHA.test(frames[i].src || '')) return true;
          }
          return !!el.querySelector('.g-recaptcha, .h-captcha, .cf-turnstile, [data-sitekey]');
        } catch(e) { return false; }
      }
      function crossLink(el) {
        try {
          var links = el.querySelectorAll('a[href]');
          for (var i = 0; i < links.length; i++) {
            var h = new URL(links[i].href, location.href).hostname;
            if (h && h !== location.hostname) return true;
          }
        } catch(e) {}
        return false;
      }
      function fixedAncestor(el) {
        var node = el;
        for (var d = 0; d < 6 && node && node !== document.body; d++) {
          var s = getComputedStyle(node);
          if (s.position === 'fixed' || s.position === 'absolute') return node;
          node = node.parentElement;
        }
        return el;
      }
      function sweep() {
        var vw = window.innerWidth, vh = window.innerHeight;
        if (!vw || !vh) return;
        var count = 0;
        var candidates = document.querySelectorAll(
          'body > div, body > iframe, body > ins, body > section, body > aside,' +
          'div[style*="z-index"], iframe[style*="z-index"]');
        candidates.forEach(function(el) {
          try {
            if (!el.isConnected || hasRealCaptcha(el)) return;
            var r = el.getBoundingClientRect();
            if (r.width < 120 || r.height < 80) return;
            var s = getComputedStyle(el);
            if (s.position !== 'fixed' && s.position !== 'absolute') return;
            var z = parseInt(s.zIndex, 10);
            var covers = r.width >= vw * 0.6 && r.height >= vh * 0.5;
            var dialogSize = r.width >= vw * 0.45 && r.height >= vh * 0.22;
            if (!covers && !(dialogSize && !isNaN(z) && z >= 100)) return;
            var tag = el.tagName.toLowerCase();
            var text = (el.textContent || '').slice(0, 600);
            var fakeDialog = FAKE.test(text);
            var frameCross = false;
            if (tag === 'iframe' && el.src) {
              try {
                var fh = new URL(el.src, location.href).hostname;
                frameCross = !!fh && fh !== location.hostname && !REAL_CAPTCHA.test(el.src);
              } catch(e) {}
            }
            var cls = ((el.className && el.className.toString) ? el.className.toString() : '') +
                      ' ' + (el.id || '');
            var adLike = /ad|popup|popunder|overlay|interstitial|modal-ad/i.test(cls);
            if (fakeDialog || (covers && frameCross) ||
                (covers && adLike) || (dialogSize && fakeDialog) ||
                (covers && crossLink(el) && adLike)) {
              var target = fixedAncestor(el);
              if (target && target !== document.body) {
                target.remove();
                count++;
              }
            }
          } catch(e) {}
        });
        if (count > 0) report(count);
      }
      var scheduled = false;
      function schedule() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(function() { scheduled = false; sweep(); }, 350);
      }
      new MutationObserver(schedule).observe(document.documentElement,
        {childList: true, subtree: true});
      setInterval(function(){ if (!document.hidden) sweep(); }, 2500);
      sweep();
    })();
    """

    /// X (twitter.com / x.com) logged-out login wall: hide the
    /// "ログインしろ" modal and bottom banner so the timeline /
    /// explore content behind them stays readable without an account,
    /// and undo the scroll lock the modal installs. Nodes are hidden
    /// with display:none, never removed (React re-renders / crashes
    /// when its nodes are detached). A dialog is only hidden when it
    /// actually contains a login/signup call-to-action, so media
    /// viewers and other real dialogs are untouched. Honest limit:
    /// X decides server-side what logged-out visitors may see; some
    /// pages (home timeline, profiles in some regions) still redirect
    /// to a login page that no client-side hiding can turn into
    /// content. The start-page shortcut therefore opens /explore.
    static let xGuard = """
    (function() {
      if (window.__noiselessX) return;
      window.__noiselessX = true;
      if (!/(^|\\.)(x\\.com|twitter\\.com)$/.test(location.hostname)) return;
      var LOGIN_HREF = /\\/(i\\/flow\\/(login|signup)|login|signup)(\\?|$|\\/)/;
      function injectStyle() {
        try {
          if (document.getElementById('noiseless-x-style')) return;
          var st = document.createElement('style');
          st.id = 'noiseless-x-style';
          // :has() lets CSS hide only dialogs that contain a login CTA,
          // before first paint, without touching media dialogs.
          st.textContent = [
            '[role="dialog"]:has(a[href*="/i/flow/login"]),',
            '[role="dialog"]:has(a[href*="/i/flow/signup"]),',
            '[data-testid="sheetDialog"]:has(a[href*="/i/flow/login"]),',
            '[data-testid="sheetDialog"]:has(a[href*="/i/flow/signup"]),',
            '[aria-modal="true"]:has(a[href*="/login"])',
            '{display:none !important;}'
          ].join('');
          (document.head || document.documentElement).appendChild(st);
        } catch(e) {}
      }
      function containsLoginCTA(el) {
        try {
          var links = el.querySelectorAll('a[href]');
          for (var i = 0; i < links.length; i++) {
            var href = links[i].getAttribute('href') || '';
            if (LOGIN_HREF.test(href)) return true;
          }
          var text = (el.textContent || '').slice(0, 400);
          return /(ログイン|Log in|Sign up|アカウントを作成)/.test(text) &&
                 /(ログイン|Log in)/.test(text);
        } catch(e) { return false; }
      }
      function hide(el) {
        try { el.style.setProperty('display', 'none', 'important'); } catch(e) {}
      }
      function unlockScroll() {
        try {
          [document.documentElement, document.body].forEach(function(el) {
            if (!el) return;
            var s = getComputedStyle(el);
            if (s.overflow === 'hidden' || s.overflowY === 'hidden') {
              el.style.setProperty('overflow', 'visible', 'important');
              el.style.setProperty('overflow-y', 'visible', 'important');
            }
            if (el.style.position === 'fixed') {
              el.style.removeProperty('position');
            }
          });
        } catch(e) {}
      }
      function sweep() {
        try {
          injectStyle();
          var hidSomething = false;
          var hidDialog = false;
          // Login modal / sheet dialog.
          document.querySelectorAll(
            '[role="dialog"], [data-testid="sheetDialog"], [aria-modal="true"]'
          ).forEach(function(el) {
            if (el.querySelector('video, img[src*="media"]') &&
                !containsLoginCTA(el)) return;
            if (containsLoginCTA(el)) {
              hide(el); hidSomething = true; hidDialog = true;
            }
          });
          // Bottom login/signup banner: climb from a login link to the
          // fixed banner container, but never into the timeline itself.
          document.querySelectorAll('a[href]').forEach(function(a) {
            var href = a.getAttribute('href') || '';
            if (!LOGIN_HREF.test(href)) return;
            var node = a.parentElement;
            for (var depth = 0; depth < 7 && node && node !== document.body; depth++) {
              if (node.querySelector('[data-testid="tweet"], article')) break;
              var s = getComputedStyle(node);
              var r = node.getBoundingClientRect();
              if ((s.position === 'fixed' || s.position === 'sticky') &&
                  r.width >= window.innerWidth * 0.7 &&
                  r.height > 0 && r.height <= window.innerHeight * 0.45) {
                hide(node);
                hidSomething = true;
                break;
              }
              node = node.parentElement;
            }
          });
          // Dimming mask left behind by a hidden login dialog only;
          // a mask on its own may belong to a media viewer.
          if (hidDialog) document.querySelectorAll('[data-testid="mask"]').forEach(function(el) {
            var r = el.getBoundingClientRect();
            if (r.width >= window.innerWidth * 0.9 &&
                r.height >= window.innerHeight * 0.9) {
              hide(el);
              hidSomething = true;
            }
          });
          // In-timeline "log in to see more" prompt cells (no tweet in
          // them, just the CTA).
          document.querySelectorAll('[data-testid="cellInnerDiv"]').forEach(function(el) {
            if (el.querySelector('[data-testid="tweet"], article')) return;
            if (containsLoginCTA(el)) {
              var r = el.getBoundingClientRect();
              if (r.height > 0 && r.height <= window.innerHeight * 0.6) {
                hide(el);
                hidSomething = true;
              }
            }
          });
          if (hidSomething) unlockScroll();
        } catch(e) {}
      }
      var scheduled = false;
      function schedule() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(function() { scheduled = false; sweep(); }, 250);
      }
      new MutationObserver(schedule)
        .observe(document.documentElement, {childList: true, subtree: true});
      setInterval(function(){ if (!document.hidden) sweep(); }, 2000);
      sweep();
    })();
    """

    /// Layout reset run (page world) after split start/stop, divider
    /// drag end, tab switch and foreground return. Exits any leftover
    /// fake fullscreen, then fires resize so players / responsive
    /// layouts recompute against the real pane size instead of keeping
    /// stale dimensions (the "分割解除後にレイアウトとタッチ位置が
    /// とんでもなくずれる" state). Does not scroll the page or touch
    /// the DOM structure.
    static let layoutReset = """
    (function() {
      try {
        if (window.__noiselessExitFakeFullscreen) window.__noiselessExitFakeFullscreen();
      } catch(e) {}
      try {
        var fire = function() {
          window.dispatchEvent(new Event('resize'));
          // Force a synchronous reflow so the next paint uses the
          // recomputed layout.
          void document.documentElement.offsetHeight;
        };
        fire();
        setTimeout(fire, 150);
        setTimeout(fire, 450);
      } catch(e) {}
      return true;
    })()
    """

    /// One gentle media-recovery probe (isolated world, so it can read
    /// the intent flags mediaWatcher stored on the elements). Returns
    /// "state|currentTime" where state is one of:
    /// none / playing / resumed / stalled / error / paused-intentional.
    /// Native code decides whether a reload is warranted; this script
    /// never reloads and resumes at most the videos that were playing
    /// before backgrounding (wantPlay), exactly once per call.
    static let mediaRecoveryProbe = """
    (function() {
      try {
        var vids = document.querySelectorAll('video');
        if (!vids.length) return 'none|0';
        var state = 'paused-intentional';
        var time = 0;
        vids.forEach(function(m) {
          if (m.currentTime > time) time = m.currentTime;
          if (m.error) { state = 'error'; return; }
          if (m.ended) return;
          if (!m.paused && m.readyState > 2) {
            if (state !== 'error') state = 'playing';
            return;
          }
          if (!m.paused && m.readyState <= 2) {
            // Claims to play but has no data: kick once, report
            // stalled so native can re-check shortly after.
            var pr = m.play();
            if (pr && pr.catch) pr.catch(function(){});
            if (state !== 'error' && state !== 'playing') state = 'stalled';
            return;
          }
          if (m.paused && m.__noiselessWantPlay) {
            var pr2 = m.play();
            if (pr2 && pr2.catch) pr2.catch(function(){});
            if (state !== 'error' && state !== 'playing') state = 'resumed';
          }
        });
        return state + '|' + time;
      } catch(e) { return 'none|0'; }
    })()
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
