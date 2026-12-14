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
      var REAL_CAPTCHA = /google\\.com\\/recaptcha|recaptcha\\.net|hcaptcha\\.com|challenges\\.cloudflare\\.com|turnstile/i;
      function protectedEl(el) {
        // Never strip real CAPTCHA, a player, a form (login/search)
        // or semantic page chrome, however overlay-like they look.
        try {
          if (el.querySelector('video, audio, input, select, textarea, form, ' +
              '.g-recaptcha, .h-captcha, .cf-turnstile, [data-sitekey]')) return true;
          var frames = el.querySelectorAll('iframe[src]');
          for (var i = 0; i < frames.length; i++) {
            if (REAL_CAPTCHA.test(frames[i].src || '')) return true;
          }
          var tag = el.tagName.toLowerCase();
          if (tag === 'header' || tag === 'nav' || tag === 'footer') return true;
          var role = (el.getAttribute && el.getAttribute('role')) || '';
          if ((role === 'dialog' || role === 'alertdialog') &&
              (el.textContent || '').trim().length > 40) return true;
        } catch(e) {}
        return false;
      }
      function crossHref(el) {
        try {
          var href = el.getAttribute && el.getAttribute('href');
          if (!href) return false;
          var h = new URL(href, location.href).hostname;
          return !!h && h !== location.hostname;
        } catch(e) { return false; }
      }
      function looksLikeHijack(el, vw, vh) {
        var r = el.getBoundingClientRect();
        if (r.width < vw * 0.45 || r.height < vh * 0.3) return false;
        var s = getComputedStyle(el);
        if (s.position !== 'fixed' && s.position !== 'absolute') return false;
        var z = parseInt(s.zIndex, 10);
        if (isNaN(z) || z < 10) return false;
        if (protectedEl(el)) return false;
        var tag = el.tagName.toLowerCase();
        var cls = (el.className && el.className.toString) ? el.className.toString().toLowerCase() : '';
        var id = (el.id || '').toLowerCase();
        var adLike = /ad|popup|popunder|overlay|banner|promo|interstitial|click/.test(cls + ' ' + id);
        var crossLink = crossHref(el);
        var hasAdFrame = !!el.querySelector && !!el.querySelector('iframe[src*="doubleclick"], iframe[src*="googlesyndication"], iframe[src*="adnxs"], iframe[src*="popads"], iframe[src*="propeller"], iframe[src*="adsterra"], iframe[src*="exoclick"], iframe[src*="monetag"]');
        var empty = (el.textContent || '').trim().length === 0 &&
          !(el.querySelector && el.querySelector('img, svg, canvas, button'));
        var clicky = s.cursor === 'pointer' || el.hasAttribute('onclick');
        // Transparent / empty click-catcher over most of the pane, a
        // cross-domain full-cover link, or an ad frame in an ad-like
        // wrapper. A visible, text-bearing same-site panel is left.
        if (isTransparent(el) && (crossLink || adLike || tag === 'a' || empty)) return true;
        if (empty && clicky && (crossLink || adLike || z >= 1000)) return true;
        if (hasAdFrame && adLike) return true;
        if (tag === 'iframe' && crossLinkFrame(el) && z >= 100 &&
            r.width >= vw * 0.6 && r.height >= vh * 0.45) return true;
        return false;
      }
      function crossLinkFrame(el) {
        try {
          if (!el.src) return false;
          var h = new URL(el.src, location.href).hostname;
          return !!h && h !== location.hostname && !REAL_CAPTCHA.test(el.src);
        } catch(e) { return false; }
      }
      function sweep() {
        var vw = window.innerWidth, vh = window.innerHeight;
        if (!vw || !vh) return;
        var els = document.querySelectorAll(
          'body > a, body > div, body > iframe, body > ins, body > section,' +
          'a[target="_blank"], div[style*="z-index"], a[style*="z-index"],' +
          'iframe[style*="z-index"], [class*="popunder"], [id*="popunder"],' +
          '[class*="overlay-ad"], [class*="ad-overlay"]');
        var count = 0;
        els.forEach(function(el) {
          try {
            if (el.isConnected && looksLikeHijack(el, vw, vh)) {
              el.remove();
              count++;
            }
          } catch(e) {}
        });
        if (count > 0) { removed += count; report(count); }
      }
      // Click-time backstop: overlays injected between sweeps (the
      // classic "first tap anywhere opens an ad" on streaming sites)
      // are removed and the hijacked click swallowed, so it cannot
      // navigate this pane to the ad. The user's next tap then lands
      // on the real control underneath.
      var isYouTube = /(^|\\.)youtube\\.com$/.test(location.hostname);
      ['click', 'auxclick'].forEach(function(type) {
        document.addEventListener(type, function(e) {
          try {
            // Never intercept clicks on YouTube: the player surface
            // itself (video/img) matches the transparent-catcher
            // shape and was being deleted (build-20 regression).
            if (isYouTube) return;
            var vw = window.innerWidth, vh = window.innerHeight;
            var node = e.target;
            for (var d = 0; d < 4 && node && node !== document.body; d++) {
              if (node.nodeType === 1 && looksLikeHijack(node, vw, vh)) {
                e.preventDefault();
                e.stopPropagation();
                e.stopImmediatePropagation();
                node.remove();
                removed++;
                report(1);
                return;
              }
              // Invisible / empty cross-domain new-tab link, any size:
              // no visible label means the user cannot have meant it.
              if (node.tagName === 'A' && crossHref(node) &&
                  (node.getAttribute('target') === '_blank') &&
                  ((node.textContent || '').trim().length === 0 ||
                   isTransparent(node))) {
                var r = node.getBoundingClientRect();
                if (r.width >= vw * 0.3 || r.height >= vh * 0.25) {
                  e.preventDefault();
                  e.stopPropagation();
                  e.stopImmediatePropagation();
                  node.remove();
                  removed++;
                  report(1);
                  return;
                }
              }
              node = node.parentElement;
            }
          } catch(err) {}
        }, true);
      });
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
      // Captions default OFF. YouTube re-enables them per video from
      // the account / PREF state, which the user found annoying on
      // every video. Preference lives in localStorage + a dataset
      // flag: unset means off; if the user turns captions ON by hand
      // we record that and stop forcing them off (until they turn
      // them off by hand again). Our own programmatic toggle is
      // timestamped so it is never mistaken for a manual choice.
      var captionsWanted = false;
      try {
        captionsWanted =
          window.localStorage.getItem('noiseless-captions') === 'on';
      } catch(e) {}
      var captionVideoKey = '';
      var captionOffTries = 0;
      var captionProgrammaticAt = 0;
      var lastCaptionScan = 0;
      function applyCaptionFlag() {
        try {
          document.documentElement.dataset.noiselessCaptions =
            captionsWanted ? 'on' : 'off';
        } catch(e) {}
      }
      function setCaptionsWanted(on, manual) {
        captionsWanted = !!on;
        applyCaptionFlag();
        if (manual) {
          try {
            window.localStorage.setItem(
              'noiseless-captions', captionsWanted ? 'on' : 'off');
          } catch(e) {}
        }
      }
      applyCaptionFlag();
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
            '{display:none !important;}',
            // Caption backstop while captions are unwanted: covers
            // builds with no CC button (mobile settings-menu only)
            // and the brief window before the button toggle lands.
            // The dataset flag flips the moment the user turns
            // captions on by hand, so manual ON shows immediately.
            'html[data-noiseless-captions="off"] .ytp-caption-window-container,',
            'html[data-noiseless-captions="off"] .caption-window,',
            'html[data-noiseless-captions="off"] .ytp-caption-segment',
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
      function captionButton(player) {
        var scope = player || document;
        var selectors = [
          '.ytp-subtitles-button', '.ytp-cc-button',
          'button[aria-label*="字幕"]', 'button[aria-label*="Subtitles"]',
          'button[aria-label*="Captions"]', 'button[aria-label*="captions"]'
        ];
        for (var i = 0; i < selectors.length; i++) {
          var el = scope.querySelector(selectors[i]);
          if (el) return el;
        }
        return null;
      }
      function captionsAreOn(player, video) {
        var btn = captionButton(player);
        if (btn) {
          if (btn.getAttribute('aria-pressed') === 'true') return true;
          if (btn.classList && btn.classList.contains('ytp-button-active')) return true;
          var label = btn.getAttribute('aria-label') || '';
          // Some builds label the button with the action it performs:
          // "字幕をオフにする" / "Turn off subtitles" means currently ON.
          if (/オフにする|turn off|disable/i.test(label)) return true;
          if (btn.getAttribute('aria-pressed') === 'false' ||
              /オンにする|turn on|enable/i.test(label)) return false;
        }
        // Fallback: a visible caption window with text in it.
        try {
          var win = (player || document).querySelector(
            '.ytp-caption-window-container, .caption-window');
          if (win && (win.textContent || '').trim().length > 0) {
            var s = getComputedStyle(win);
            if (s.display !== 'none' && s.visibility !== 'hidden') return true;
          }
        } catch(e) {}
        return false;
      }
      function enforceCaptions(player, video) {
        try {
          applyCaptionFlag();
          // Native text tracks (rare on YouTube, cheap to silence).
          if (!captionsWanted && video && video.textTracks) {
            for (var i = 0; i < video.textTracks.length; i++) {
              var track = video.textTracks[i];
              if ((track.kind === 'captions' || track.kind === 'subtitles') &&
                  track.mode === 'showing') {
                track.mode = 'disabled';
              }
            }
          }
          if (captionsWanted) return;
          // One enforcement burst per video: YouTube turns captions
          // back on at video start, so retry a few times while the
          // player settles, then leave it alone (the CSS gate above
          // keeps them invisible regardless, and a later manual ON
          // must not be fought).
          var key = location.pathname + location.search;
          if (key !== captionVideoKey) {
            captionVideoKey = key;
            captionOffTries = 0;
          }
          if (captionOffTries >= 6) return;
          if (!captionsAreOn(player, video)) return;
          // No programmatic CC-button click: on mobile builds it
          // opens the settings menu over the player and steals
          // taps. The CSS gate + textTracks disabling above are
          // enough to keep captions invisible.
          captionOffTries++;
        } catch(e) {}
      }
      // Manual toggle detection: a real tap on the CC button (or a
      // captions row in the settings menu) flips the stored
      // preference to whatever state results, and enforcement stops
      // fighting it. Programmatic clicks above are excluded.
      document.addEventListener('click', function(e) {
        try {
          if (Date.now() - captionProgrammaticAt < 600) return;
          var t = e.target;
          if (!t || !t.closest) return;
          var btn = t.closest(
            '.ytp-subtitles-button, .ytp-cc-button, ' +
            'button[aria-label*="字幕"], button[aria-label*="Subtitles"], ' +
            'button[aria-label*="Captions"]');
          var menuRow = null;
          if (!btn) {
            var row = t.closest(
              '.ytp-menuitem, [role="menuitem"], [role="menuitemradio"], ' +
              'ytm-menu-item, .menu-item');
            if (row && /字幕|subtitles|captions/i.test(row.textContent || '')) {
              menuRow = row;
            }
          }
          if (!btn && !menuRow) return;
          if (menuRow || !btn.hasAttribute('aria-pressed')) {
            // No reliable state to read back (mobile menu builds, and
            // our own CSS gate hides the caption window we would
            // probe): a manual tap is a toggle of the preference.
            // For a menu row this fires when the row is chosen; if
            // the user instead picks "オフ" explicitly while already
            // off, the next manual tap corrects it.
            if (menuRow && /オフ|off/i.test(menuRow.textContent || '') &&
                !/オン|on/i.test(menuRow.textContent || '')) {
              setCaptionsWanted(false, true);
            } else {
              setCaptionsWanted(!captionsWanted, true);
            }
            captionOffTries = 0;
            return;
          }
          // Read the resulting state after the player applies it.
          setTimeout(function() {
            try {
              var player = document.querySelector('.html5-video-player');
              var video = document.querySelector('video');
              setCaptionsWanted(captionsAreOn(player, video), true);
              captionOffTries = 0;
            } catch(err) {}
          }, 350);
        } catch(err) {}
      }, true);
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
        // Strict: only the player's own ad state classes. The old
        // build-20 version also treated the mere EXISTENCE of ad
        // overlay/skip nodes anywhere in the document as "ad
        // showing"; those nodes linger hidden after an ad (or from
        // a previous SPA player), so the main video was blacked
        // out (opacity 0), muted and seeked to the end forever.
        try {
          if (!player) return false;
          return player.classList.contains('ad-showing') ||
                 player.classList.contains('ad-interrupting');
        } catch(e) {}
        return false;
      }
      function restoreVideo(video) {
        hiding = false;
        if (hiddenVideo) hiddenVideo.style.removeProperty('opacity');
        hiddenVideo = null;
        if (video) {
          video.style.removeProperty('opacity');
          if (wasMuted !== null) { video.muted = wasMuted; wasMuted = null; }
        }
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
          if (!player || !video) { if (hiding) restoreVideo(video); return; }
          var adShowing = adIsShowing(player);
          if (!adShowing && Date.now() - lastCaptionScan > 500) {
            lastCaptionScan = Date.now();
            enforceCaptions(player, video);
          }
          var skip = adShowing ? findSkipButton(player) : null;
          if (skip) clickSkip(skip);
          var close = document.querySelector('.ytp-ad-overlay-close-button');
          if (close && isUsable(close)) { try { close.click(); } catch(e) {} }
          // Failsafe: never black out / mute / fast-forward for
          // more than 40s continuously. If detection is stuck on,
          // restore picture, sound and speed and stand down.
          if (adShowing && adSince && Date.now() - adSince > 40000) {
            restoreVideo(video);
            player.style.removeProperty('background');
            var wantRate = parseFloat((document.documentElement.dataset || {}).noiselessRate || '1');
            try { video.playbackRate = (isFinite(wantRate) && wantRate > 0) ? wantRate : 1; } catch(e) {}
            adSince = Date.now(); // re-arm; next burst needs a fresh ad state
            counted = false;
            return;
          }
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
            if (hiding) restoreVideo(video);
            player.style.removeProperty('background');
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
      // Native fullscreen covers the auto-tap stop bar, so native
      // code stops tapping when it begins (split fake-fullscreen
      // stays inside the pane and does not count: in this isolated
      // world fullscreenElement is the native value, null for fake).
      ['fullscreenchange', 'webkitfullscreenchange', 'webkitbeginfullscreen']
        .forEach(function(ev) {
          document.addEventListener(ev, function() {
            try {
              if (ev === 'webkitbeginfullscreen' ||
                  document.fullscreenElement ||
                  document.webkitFullscreenElement) {
                window.webkit.messageHandlers.noiseless.postMessage(
                  {type:'fullscreen'});
              }
            } catch(e) {}
          }, true);
        });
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
        m.__noiselessStallSeeked = 0;
        m.__noiselessStallReported = 0;
        m.__noiselessWaitingSince = 0;
        m.__noiselessErrorSince = 0;
        m.__noiselessPausedKickAt = 0;
        m.__noiselessPausedKickSuppressedUntil = 0;
        m.addEventListener('waiting', function() {
          if (!m.__noiselessWaitingSince) {
            m.__noiselessWaitingSince = Date.now();
          }
        });
        m.addEventListener('playing', function() {
          m.__noiselessWaitingSince = 0;
          m.__noiselessErrorSince = 0;
          m.__noiselessLastAdvance = Date.now();
        });
        m.addEventListener('error', function() {
          if (!m.__noiselessErrorSince) {
            m.__noiselessErrorSince = Date.now();
          }
        }, true);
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
          // If a watchdog kick while paused is immediately undone by
          // a system pause (the other pane owns the audio session),
          // stop kicking this video for a while: retrying is exactly
          // the alternating-stop loop. It stays paused, honestly.
          if (m.__noiselessPausedKickAt &&
              Date.now() - m.__noiselessPausedKickAt < 5000 &&
              Date.now() - lastUserTap >= 900) {
            m.__noiselessPausedKickSuppressedUntil = Date.now() + 60000;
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
      // Stall watchdog for the "一生ロード中" state. Covered shapes:
      //  (a) claims to play, no data (readyState <= 2), clock frozen;
      //  (b) claims to play WITH data but the clock is frozen anyway
      //      (decoder / MSE stall the old readyState gate missed);
      //  (c) paused with playback intent and no data at all (spinner
      //      after backgrounding / a play tap that never started) —
      //      a system pause from the other pane normally keeps its
      //      buffered data (readyState >= 3), so requiring
      //      readyState <= 1 plus network loading keeps this from
      //      reloading a pane the system merely paused;
      //  (d) a media error that never recovers.
      // Kicks are gentle (play(), then one same-position seek to
      // force a fresh buffer request; never load(), which would
      // destroy an MSE/blob player). Reporting asks native code to
      // reload, which has its own 60s cooldown and on-screen check.
      // A video whose clock is advancing is never touched: progress
      // is measured with an epsilon so timestamp jitter cannot fake
      // progress, and any real advance resets every clock.
      function resetStallClocks() {
        var now = Date.now();
        document.querySelectorAll('video').forEach(function(m) {
          watchMedia(m);
          m.__noiselessLastAdvance = now;
          m.__noiselessWaitingSince = 0;
        });
      }
      // Background time must not count as buffering: without this,
      // returning to the app fired an instant false "stalled".
      document.addEventListener('visibilitychange', function() {
        if (!document.hidden) resetStallClocks();
      });
      setInterval(function() {
        if (document.hidden) { resetStallClocks(); return; }
        try {
          document.querySelectorAll('video').forEach(function(m) {
            watchMedia(m);
            var now = Date.now();
            // Real progress (also covers seeks and ad fast-forward).
            if (m.currentTime > m.__noiselessLastTime + 0.2 ||
                m.currentTime < m.__noiselessLastTime - 1) {
              m.__noiselessLastTime = m.currentTime;
              m.__noiselessLastAdvance = now;
              m.__noiselessWaitingSince = 0;
              return;
            }
            var adShowing = false;
            try {
              var player = m.closest && m.closest('.html5-video-player');
              adShowing = !!(player && (player.classList.contains('ad-showing') ||
                player.classList.contains('ad-interrupting')));
            } catch(e) {}
            // Intent is normally the tracked wantPlay flag; a very
            // recent tap on the player also counts while the video
            // still has no data, which is the first-load spinner
            // shape where no 'play' event has fired yet. (A pause
            // tap on a loaded video has readyState > 1 and is not
            // affected.)
            var intent = m.__noiselessWantPlay ||
              (now - lastUserTap < 12000 && m.readyState <= 1 &&
               m.networkState === 2);
            var noDataPaused = m.paused && intent && m.readyState <= 1 &&
              (m.networkState === 2 || m.readyState === 0) &&
              now >= (m.__noiselessPausedKickSuppressedUntil || 0);
            var playingStuck = !m.paused && intent;
            var errorStuck = !!m.error && intent &&
              m.__noiselessErrorSince &&
              now - m.__noiselessErrorSince > 6000;
            if (m.ended || !intent || adShowing ||
                m.playbackRate === 0 ||
                (!playingStuck && !noDataPaused && !errorStuck)) {
              // Not stalled right now: restart the stall clock so a
              // long intentional / system pause never counts.
              m.__noiselessLastAdvance = now;
              return;
            }
            var stuckFor = now - m.__noiselessLastAdvance;
            // readyState > 2 with a frozen clock gets a longer fuse:
            // it can be a brief decoder hiccup, and it is also the
            // shape closest to healthy playback.
            var kickAfter = (playingStuck && m.readyState > 2) ? 12000 : 8000;
            var reportAfter = (playingStuck && m.readyState > 2) ? 25000 : 18000;
            if (errorStuck) reportAfter = 6000;
            if (stuckFor > kickAfter &&
                now - m.__noiselessStallKicked > 12000) {
              m.__noiselessStallKicked = now;
              if (m.paused) m.__noiselessPausedKickAt = now;
              var pr = m.play();
              if (pr && pr.catch) pr.catch(function(){});
            }
            // No same-position re-seek: on MSE players (YouTube)
            // it triggers rebuffering and can manufacture the
            // endless-loading loop it was meant to cure.
            if ((stuckFor > reportAfter || errorStuck) &&
                now - m.__noiselessStallReported > 90000) {
              m.__noiselessStallReported = now;
              try {
                window.webkit.messageHandlers.noiseless.postMessage(
                  {type:'stalled', time: m.currentTime || 0});
              } catch(e) {}
            }
          });
        } catch(e) {}
      }, 2000);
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

      // Pane-size tracking. 100vw/100vh do not reliably track a
      // split pane's height in WKWebView (the fake-fullscreen box
      // kept the pre-resize / full-screen height, so the video's
      // bottom and its control bar sat below the visible pane —
      // which also read as "tap shows no controls"). Explicit pixel
      // sizes from innerWidth/innerHeight, kept in CSS variables
      // and refreshed on every real resize, track the pane exactly.
      function updateViewportVars() {
        try {
          var root = document.documentElement;
          if (!root) return;
          root.style.setProperty('--nl-vw', window.innerWidth + 'px');
          root.style.setProperty('--nl-vh', window.innerHeight + 'px');
          root.classList.toggle('noiseless-split', !!window.__noiselessSplit);
        } catch(e) {}
      }
      function injectSplitStyle() {
        try {
          if (document.getElementById('noiseless-split-style')) return;
          var st = document.createElement('style');
          st.id = 'noiseless-split-style';
          st.textContent = [
            // Small pane: cap the player (and any video) at the
            // pane height so shrinking the split ratio shrinks the
            // video instead of cropping its bottom. max-* only caps,
            // never upscales, and nothing is removed from the DOM.
            'html.noiseless-split .html5-video-player,',
            'html.noiseless-split #movie_player',
            '{max-height:var(--nl-vh,100vh) !important;}',
            // NOTE: no max-height/object-fit forced on the video
            // element itself (build-20): YouTube sizes its click
            // layers from the video box, and forcing it desynced
            // tap targets from the picture. Player cap only.
            // Fake fullscreen box: class-level backstop in case the
            // player rewrites the element's inline style or class.
            '.noiseless-fake-fs-el{position:fixed !important;',
            'top:0 !important;left:0 !important;right:auto !important;',
            'bottom:auto !important;',
            'width:var(--nl-vw,100vw) !important;',
            'height:var(--nl-vh,100vh) !important;',
            'max-width:none !important;max-height:none !important;',
            'margin:0 !important;padding:0 !important;',
            'background:#000 !important;z-index:2147483647 !important;',
            'transform:none !important;opacity:1 !important;',
            'visibility:visible !important;pointer-events:auto !important;}',
            '.noiseless-fake-fs-el video{width:100% !important;',
            'height:100% !important;max-width:100% !important;',
            'max-height:100% !important;left:0 !important;top:0 !important;',
            'object-fit:contain !important;}',
            // The site header (YouTube logo bar) must never paint
            // over the fake-fullscreen video. Hidden only while
            // fake fullscreen is active; never removed.
            'html.noiseless-fake-fs ytd-masthead,',
            'html.noiseless-fake-fs #masthead-container,',
            'html.noiseless-fake-fs ytm-mobile-topbar-renderer,',
            'html.noiseless-fake-fs .mobile-topbar-header,',
            'html.noiseless-fake-fs tp-yt-app-header',
            '{visibility:hidden !important;}',
            // Decorative layers must not swallow the tap that is
            // supposed to reveal the controls, and the control bar
            // stays pinned inside the pane.
            'html.noiseless-fake-fs .ytp-gradient-top,',
            'html.noiseless-fake-fs .ytp-gradient-bottom,',
            'html.noiseless-fake-fs .ytp-caption-window-container',
            '{pointer-events:none !important;}',
            'html.noiseless-fake-fs .ytp-chrome-bottom',
            '{bottom:0 !important;}'
          ].join('');
          (document.head || document.documentElement).appendChild(st);
        } catch(e) {}
      }
      injectSplitStyle();
      updateViewportVars();
      document.addEventListener('DOMContentLoaded', function() {
        injectSplitStyle();
        updateViewportVars();
      });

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
            // Property as well as attribute: some players read /
            // reset the property, and inline playback is what keeps
            // a video from seizing the native fullscreen / media
            // session. (It cannot make two panes audible at once —
            // iOS has one media session — but it stops the extra
            // pauses that native-fullscreen handoffs caused.)
            try { v.playsInline = true; } catch(e) {}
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
        injectSplitStyle();
        updateViewportVars();
        makeInline(document);
        // Split turned off while a fake (pane) fullscreen was active:
        // restore the element instead of leaving it fixed/full-size,
        // which was one source of the broken layout after unsplitting.
        // Split still on (ratio change / normalize): keep fake
        // fullscreen and refit it to the new pane size instead of
        // dropping out of fullscreen mid-resize.
        if (!window.__noiselessSplit && fakeEl) exitFake();
        else if (fakeEl) refitFake();
      };
      window.__noiselessExitFakeFullscreen = function() { if (fakeEl) exitFake(); };
      window.__noiselessRefitFakeFullscreen = function() {
        injectSplitStyle();
        updateViewportVars();
        if (fakeEl) refitFake();
      };
      // A player that strips playsinline after insertion gets it
      // back immediately (attribute-only observer, so this stays
      // cheap on mutation-heavy pages).
      try {
        new MutationObserver(function(muts) {
          muts.forEach(function(mut) {
            var v = mut.target;
            if (v && v.tagName === 'VIDEO' &&
                !v.hasAttribute('playsinline')) {
              v.setAttribute('playsinline', '');
              v.setAttribute('webkit-playsinline', '');
              try { v.playsInline = true; } catch(e) {}
            }
          });
        }).observe(document.documentElement, {
          attributes: true, subtree: true,
          attributeFilter: ['playsinline', 'webkit-playsinline']
        });
      } catch(e) {}
      document.addEventListener('play', function(e) {
        var v = e.target;
        if (v && v.tagName === 'VIDEO') {
          if (!v.hasAttribute('playsinline')) {
            v.setAttribute('playsinline', '');
            v.setAttribute('webkit-playsinline', '');
          }
          try { v.playsInline = true; } catch(err) {}
        }
      }, true);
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
        updateViewportVars();
        try {
          el.classList.add('noiseless-fake-fs-el');
          document.documentElement.classList.add('noiseless-fake-fs');
        } catch(e) {}
        var st = el.style;
        st.setProperty('position', 'fixed', 'important');
        st.setProperty('top', '0', 'important');
        st.setProperty('left', '0', 'important');
        st.setProperty('right', 'auto', 'important');
        st.setProperty('bottom', 'auto', 'important');
        // Explicit pane pixels, not vw/vh (see updateViewportVars).
        st.setProperty('width', window.innerWidth + 'px', 'important');
        st.setProperty('height', window.innerHeight + 'px', 'important');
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
        st.setProperty('pointer-events', 'auto', 'important');
        var v = el.tagName === 'VIDEO' ? el : el.querySelector('video');
        if (v && v !== el) {
          if (savedVideoStyle === undefined) savedVideoStyle = v.getAttribute('style');
          v.style.setProperty('width', '100%', 'important');
          v.style.setProperty('height', '100%', 'important');
          v.style.setProperty('max-width', '100%', 'important');
          v.style.setProperty('max-height', '100%', 'important');
          v.style.setProperty('left', '0', 'important');
          v.style.setProperty('top', '0', 'important');
          v.style.setProperty('object-fit', 'contain', 'important');
        }
      }
      // Keep fake fullscreen glued to the pane across divider drags
      // and rotations: re-apply the pixel box and nudge the player
      // to recompute its internal layout / control positions.
      var refitTimer = null;
      var fakeGuardTimer = null;
      function refitFake() {
        if (!fakeEl) return;
        if (!fakeEl.isConnected) { exitFake(); return; }
        applyFakeStyles(fakeEl);
        if (refitTimer) clearTimeout(refitTimer);
        refitTimer = setTimeout(function() {
          refitTimer = null;
          if (!fakeEl) return;
          applyFakeStyles(fakeEl);
          try { window.dispatchEvent(new Event('resize')); } catch(e) {}
        }, 120);
      }
      function startFakeGuard() {
        if (fakeGuardTimer) return;
        // Safety net for resizes that fire no event (or a player
        // that rewrites its own style/class mid-drag): while fake
        // fullscreen is active, verify the box still matches the
        // pane a few times a second and refit if it drifted.
        fakeGuardTimer = setInterval(function() {
          if (!fakeEl) {
            clearInterval(fakeGuardTimer);
            fakeGuardTimer = null;
            return;
          }
          try {
            var r = fakeEl.getBoundingClientRect();
            if (Math.abs(r.left) > 2 || Math.abs(r.top) > 2 ||
                Math.abs(r.width - window.innerWidth) > 2 ||
                Math.abs(r.height - window.innerHeight) > 2 ||
                !fakeEl.classList.contains('noiseless-fake-fs-el')) {
              refitFake();
            }
          } catch(e) {}
        }, 400);
      }
      // Real pane resizes (divider drag, rotation) refit fake
      // fullscreen and refresh the split caps. Synthetic resize
      // events (ours, for the player) only refresh variables, so
      // this cannot loop.
      window.addEventListener('resize', function(e) {
        updateViewportVars();
        if (fakeEl && e.isTrusted) refitFake();
      });
      if (window.visualViewport) {
        window.visualViewport.addEventListener('resize', function() {
          updateViewportVars();
          if (fakeEl) refitFake();
        });
      }
      window.addEventListener('orientationchange', function() {
        setTimeout(function() {
          updateViewportVars();
          if (fakeEl) refitFake();
        }, 200);
      });
      // Tap inside fake fullscreen must reveal the controls. The
      // desktop-style player wakes its chrome on mousemove, not on
      // a bare touch, and autohide can leave it invisible; forward
      // the tap position as a move (never a synthetic click, which
      // would also toggle play/pause) and clear autohide if the
      // player still has not shown the bar.
      ['touchend', 'click'].forEach(function(type) {
        document.addEventListener(type, function(e) {
          try {
            if (!fakeEl || !e.target || !fakeEl.contains(e.target)) return;
            if (e.target.closest &&
                e.target.closest('button, a, input, [role="button"], ' +
                  '.ytp-chrome-bottom, .ytp-chrome-top, .ytp-popup')) return;
            var x = window.innerWidth / 2, y = window.innerHeight / 2;
            var touch = e.changedTouches && e.changedTouches[0];
            if (touch) { x = touch.clientX; y = touch.clientY; }
            else if (typeof e.clientX === 'number') { x = e.clientX; y = e.clientY; }
            ['pointermove', 'mousemove'].forEach(function(moveType) {
              try {
                fakeEl.dispatchEvent(new MouseEvent(moveType, {
                  bubbles: true, cancelable: true, view: window,
                  clientX: x, clientY: y
                }));
              } catch(err) {}
            });
            setTimeout(function() {
              try {
                if (fakeEl && fakeEl.classList.contains('ytp-autohide')) {
                  fakeEl.classList.remove('ytp-autohide');
                }
              } catch(err) {}
            }, 80);
          } catch(err) {}
        }, true);
      });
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
        // Verify the fixed box really covers the pane viewport and
        // is actually on top. If a transformed/clipping ancestor
        // shrank or offset it, or a stacking-context ancestor lets
        // the site header paint over it (the YouTube logo bar
        // overlapping the video), move the element to <body>
        // (restored exactly on exit; moving a playing video node
        // does not reload it).
        try {
          var r = el.getBoundingClientRect();
          var covers = Math.abs(r.left) <= 2 && Math.abs(r.top) <= 2 &&
            Math.abs(r.width - window.innerWidth) <= 2 &&
            Math.abs(r.height - window.innerHeight) <= 2;
          var onTop = true;
          var probePoints = [
            [window.innerWidth / 2, 12],
            [window.innerWidth / 2, window.innerHeight / 2],
            [window.innerWidth / 2, window.innerHeight - 12]
          ];
          for (var i = 0; i < probePoints.length; i++) {
            var hit = document.elementFromPoint(
              probePoints[i][0], probePoints[i][1]);
            if (hit && hit !== el && !el.contains(hit)) { onTop = false; break; }
          }
          if ((!covers || !onTop) && document.body &&
              el.parentElement !== document.body) {
            savedParent = el.parentElement;
            savedNext = el.nextSibling;
            document.body.appendChild(el);
            applyFakeStyles(el);
          }
        } catch(e) {}
        startFakeGuard();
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
        try {
          el.classList.remove('noiseless-fake-fs-el');
          document.documentElement.classList.remove('noiseless-fake-fs');
        } catch(e) {}
        if (savedStyle === null) el.removeAttribute('style');
        else el.setAttribute('style', savedStyle);
        if (v && v !== el && savedVideoStyle !== undefined) {
          if (savedVideoStyle === null) v.removeAttribute('style');
          else v.setAttribute('style', savedVideoStyle);
          // Never resurrect an ad-blackout opacity saved before
          // entering fake fullscreen (audio-only black video).
          v.style.removeProperty('opacity');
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
      // Fake push-notification prompts ("通知を許可して再生" etc.):
      // permission is only honoured right after the user taps a
      // control that actually mentions notifications. Everything
      // else resolves as denied without showing a system prompt.
      var lastNotificationTap = 0;
      document.addEventListener('click', function(e) {
        try {
          var t = e.target && e.target.closest &&
            e.target.closest('button, a, [role="button"]');
          if (t && /通知|notification/i.test(t.textContent || '')) {
            lastNotificationTap = Date.now();
          }
        } catch(err) {}
      }, true);
      try {
        if (window.Notification && Notification.requestPermission) {
          var origRequestPermission = Notification.requestPermission;
          Notification.requestPermission = function(callback) {
            if (Date.now() - lastNotificationTap < 3000) {
              return origRequestPermission.apply(Notification, arguments);
            }
            if (typeof callback === 'function') {
              try { callback('denied'); } catch(e) {}
            }
            return Promise.resolve('denied');
          };
        }
      } catch(e) {}
      // Scam / looping JS dialogs. A single ordinary alert still
      // shows (native UI); known scam wording and alert floods do
      // not. Confirm dialogs with scam wording answer "no".
      var SCAM = /ウイルス|感染しました|当選|賞金を受け取る|virus|infected|you (have )?won|claim your (prize|reward)|call (now|support)/i;
      var alertTimes = [];
      try {
        var origAlert = window.alert;
        window.alert = function(message) {
          var now = Date.now();
          alertTimes = alertTimes.filter(function(t) { return now - t < 10000; });
          if (SCAM.test(String(message || '')) || alertTimes.length >= 2) return;
          alertTimes.push(now);
          return origAlert.apply(window, arguments);
        };
        var origConfirm = window.confirm;
        window.confirm = function(message) {
          if (SCAM.test(String(message || ''))) return false;
          return origConfirm.apply(window, arguments);
        };
      } catch(e) {}
      // Page-world click backstop (the isolated-world overlayGuard
      // cannot reliably stop page handlers): a large transparent /
      // empty cross-domain new-tab link, or a transparent click
      // catcher covering most of the pane, is removed and its click
      // swallowed before page handlers or navigation see it. A
      // visible labelled link is untouched.
      function isTransparentEl(el) {
        try {
          var s = getComputedStyle(el);
          var bg = s.backgroundColor || '';
          if (parseFloat(s.opacity) < 0.08) return true;
          if (bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)') return true;
          var parts = bg.split(',');
          return parts.length === 4 && parseFloat(parts[3]) < 0.08;
        } catch(e) { return false; }
      }
      ['click', 'auxclick'].forEach(function(type) {
        document.addEventListener(type, function(e) {
          try {
            var vw = window.innerWidth, vh = window.innerHeight;
            var node = e.target;
            for (var d = 0; d < 4 && node && node !== document.body; d++) {
              if (node.nodeType === 1) {
                var r = node.getBoundingClientRect();
                var big = r.width >= vw * 0.45 && r.height >= vh * 0.3;
                var empty = (node.textContent || '').trim().length === 0 &&
                  !(node.querySelector &&
                    node.querySelector('img, svg, canvas, button, video, input'));
                var s = getComputedStyle(node);
                var positioned = s.position === 'fixed' || s.position === 'absolute';
                var crossBlank = false;
                if (node.tagName === 'A' &&
                    node.getAttribute('target') === '_blank') {
                  try {
                    var h = new URL(node.href, location.href).hostname;
                    crossBlank = !!h && h !== location.hostname;
                  } catch(err) {}
                }
                var selfProtected = /^(VIDEO|AUDIO|IMG|CANVAS|BUTTON|INPUT|SELECT|TEXTAREA|FORM|IFRAME)$/.test(node.tagName);
                if (!selfProtected && big && positioned && empty && isTransparentEl(node) &&
                    !node.querySelector('video, input, form, .g-recaptcha, .h-captcha, .cf-turnstile')) {
                  e.preventDefault();
                  e.stopPropagation();
                  e.stopImmediatePropagation();
                  node.remove();
                  return;
                }
                if (crossBlank && empty && isTransparentEl(node) &&
                    (r.width >= vw * 0.3 || r.height >= vh * 0.25)) {
                  e.preventDefault();
                  e.stopPropagation();
                  e.stopImmediatePropagation();
                  node.remove();
                  return;
                }
              }
              node = node.parentElement;
            }
          } catch(err) {}
        }, true);
      });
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
      var FAKE = /18歳|年齢確認|あと一歩|人間であることを確認|人間ではありません|ロボットではありません|CAPTCHAにアクセス|許可をクリック|通知を許可|ウイルスに感染|当選しました|賞金|再生するには|クリックして再生|動画の準備ができました|今すぐダウンロード|verify you are (a )?human|i am not a robot|age verification|you (have )?won|allow notifications|click to (play|continue|allow)|your video is ready|download now/i;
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
          'div[style*="z-index"], iframe[style*="z-index"],' +
          '[class*="popunder"], [id*="popunder"], [class*="interstitial"],' +
          '[class*="fake-player"], [class*="ad-overlay"], [class*="overlay-ad"]');
        candidates.forEach(function(el) {
          try {
            if (!el.isConnected || hasRealCaptcha(el)) return;
            // A real player / form is never a popup, even when a
            // fake overlay sits inside the same wrapper: only the
            // overlay element itself (no video/form inside) goes.
            if (el.querySelector('video, audio, input, select, textarea, form')) return;
            var r = el.getBoundingClientRect();
            if (r.width < 120 || r.height < 80) return;
            var s = getComputedStyle(el);
            if (s.position !== 'fixed' && s.position !== 'absolute') return;
            var z = parseInt(s.zIndex, 10);
            var covers = r.width >= vw * 0.55 && r.height >= vh * 0.4;
            var dialogSize = r.width >= vw * 0.4 && r.height >= vh * 0.18;
            if (!covers && !(dialogSize && !isNaN(z) && z >= 50)) return;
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
            // Fake play button over the player: a big positioned
            // layer whose only content is a play glyph / "play"
            // label and which links off-site (or is ad-named). The
            // real player's own controls contain the video or a
            // control bar and were already excluded above.
            var trimmed = text.trim();
            var fakePlay = (dialogSize || covers) &&
              (trimmed === '▶' || trimmed === '►' ||
               /^(play|再生|▶|►)$/i.test(trimmed)) &&
              (crossLink(el) || adLike || s.cursor === 'pointer');
            var crossDialog = dialogSize && crossLink(el) && adLike &&
              !isNaN(z) && z >= 100;
            if (fakeDialog || fakePlay || crossDialog ||
                (covers && frameCross) ||
                (covers && adLike) ||
                (covers && crossLink(el) && adLike)) {
              var target = fixedAncestor(el);
              // Never take a wrapper that holds the real player or
              // a form down with the popup; remove the popup alone.
              if (target && target !== el &&
                  target.querySelector('video, audio, input, form')) {
                target = el;
              }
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
    /// drag end, tab switch and foreground return. While still split
    /// it refits (keeps) pane fake fullscreen; after unsplitting it
    /// exits any leftover fake fullscreen. Then fires resize so
    /// players / responsive
    /// layouts recompute against the real pane size instead of keeping
    /// stale dimensions (the "分割解除後にレイアウトとタッチ位置が
    /// とんでもなくずれる" state). Does not scroll the page or touch
    /// the DOM structure.
    static let layoutReset = """
    (function() {
      try {
        // Still split (divider-drag end, tab return, foreground):
        // keep pane fake-fullscreen and refit it to the new pane
        // size. Exiting here was why adjusting the split ratio
        // dropped fullscreen and left the video cropped. Only a
        // genuine unsplit exits it.
        if (window.__noiselessSplit &&
            window.__noiselessRefitFakeFullscreen) {
          window.__noiselessRefitFakeFullscreen();
        } else if (window.__noiselessExitFakeFullscreen) {
          window.__noiselessExitFakeFullscreen();
        }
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
            // Has data, but if mediaWatcher's clock says the
            // playhead has not moved for a long stretch this is a
            // decoder stall, not healthy playback. Native re-checks
            // in a few seconds, so a video that resumes advancing
            // in the meantime is reported playing then and never
            // reloaded.
            var frozenFor = m.__noiselessLastAdvance ?
              Date.now() - m.__noiselessLastAdvance : 0;
            if (frozenFor > 12000 && m.__noiselessWantPlay &&
                m.playbackRate !== 0) {
              if (state !== 'error') state = 'stalled';
            } else if (state !== 'error') {
              state = 'playing';
            }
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
            if (state !== 'error' && state !== 'playing') {
              // Paused, wanted, and still no data: this is the
              // spinner state, not a successful resume. Reporting
              // 'resumed' here used to end native recovery while
              // the video loaded forever; 'stalled' makes native
              // re-check once and only then reload.
              state = m.readyState <= 1 ? 'stalled' : 'resumed';
            }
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

    /// One synthetic tap for the auto-tap (連打) feature, run in the
    /// PAGE world so handlers see the same constructors / prototypes
    /// as a real tap.
    ///
    /// Coordinates: native code sends the target as a fraction of the
    /// WKWebView bounds. A fraction of the bounds is also the same
    /// fraction of the CSS layout viewport regardless of pageZoom
    /// (pageZoom scales both), and elementFromPoint / clientX /
    /// clientY are viewport-relative, so scroll position never has to
    /// be added natively. visualViewport additionally accounts for a
    /// leftover pinch zoom: its offset/size describe the visible part
    /// of the layout viewport, so fraction -> client coords stays
    /// exact. pageX/pageY are derived from the real scroll offsets.
    ///
    /// Event sequence mimics a real iOS tap: pointerover/enter/down,
    /// touchstart, pointerup, touchend, then the compatibility mouse
    /// events (mouseover/enter/down/up/click) — but only when neither
    /// pointerdown nor the touch events were preventDefault-ed, which
    /// is exactly when the browser itself would suppress them. That
    /// keeps games that listen to both touch and click from counting
    /// one auto-tap twice, while click-only games (Cookie Clicker)
    /// and pointer/touch games (Phaser etc.) both react. Modes:
    /// "standard" (above), "click" (mouse events only), "touch"
    /// (pointer + touch only). Synthetic events are not isTrusted;
    /// a game that checks that cannot be driven this way.
    ///
    /// Same-origin iframes are descended into (coords translated and
    /// un-scaled); cross-origin frames receive the events on the
    /// <iframe> element itself, which is all the platform allows.
    static func autoTap(fracX: Double, fracY: Double, mode: String) -> String {
        // Clamp away from the very edge: elementFromPoint at the exact
        // viewport edge can return null.
        let fx = min(max(fracX, 0.002), 0.998)
        let fy = min(max(fracY, 0.002), 0.998)
        let safeMode = ["standard", "click", "touch"].contains(mode) ? mode : "standard"
        return """
        (function() {
          var fx = \(fx), fy = \(fy), mode = '\(safeMode)';
          var vv = window.visualViewport;
          var startX = (vv ? vv.offsetLeft : 0) + fx * (vv ? vv.width : window.innerWidth);
          var startY = (vv ? vv.offsetTop : 0) + fy * (vv ? vv.height : window.innerHeight);

          function resolve(win, x, y, depth) {
            var doc = win.document;
            var el = doc.elementFromPoint(x, y);
            if (!el) return null;
            if (el.tagName === 'IFRAME' && depth < 3) {
              try {
                var inner = el.contentWindow;
                if (inner && inner.document) {
                  var r = el.getBoundingClientRect();
                  var sx = r.width / (el.clientWidth || r.width || 1);
                  var sy = r.height / (el.clientHeight || r.height || 1);
                  if (!(sx > 0)) sx = 1;
                  if (!(sy > 0)) sy = 1;
                  var hit = resolve(inner,
                    (x - r.left) / sx - (el.clientLeft || 0),
                    (y - r.top) / sy - (el.clientTop || 0),
                    depth + 1);
                  if (hit) return hit;
                }
              } catch (e) { /* cross-origin: tap the frame element */ }
            }
            return { win: win, el: el, x: x, y: y };
          }

          var hit = resolve(window, startX, startY, 0);
          if (!hit) return 'none';
          var win = hit.win, el = hit.el, x = hit.x, y = hit.y;
          var doc = win.document;
          var scrollX = win.scrollX || 0, scrollY = win.scrollY || 0;
          var pageX = x + scrollX, pageY = y + scrollY;
          var screenX = x + (win.screenX || 0), screenY = y + (win.screenY || 0);
          win.__noiselessTapSeq = (win.__noiselessTapSeq || 0) + 1;
          var pointerId = win.__noiselessTapSeq;

          function mouseInit(buttons) {
            return {
              bubbles: true, cancelable: true, composed: true, view: win,
              detail: 1, button: 0, buttons: buttons,
              clientX: x, clientY: y, pageX: pageX, pageY: pageY,
              screenX: screenX, screenY: screenY,
              movementX: 0, movementY: 0,
              ctrlKey: false, altKey: false, shiftKey: false, metaKey: false
            };
          }
          function fireMouse(type, buttons, bubbles) {
            try {
              var init = mouseInit(buttons);
              if (bubbles === false) init.bubbles = false;
              return el.dispatchEvent(new win.MouseEvent(type, init));
            } catch (e) { return true; }
          }
          function firePointer(type, buttons, pressure, bubbles) {
            try {
              if (!win.PointerEvent) return true;
              var init = mouseInit(buttons);
              if (bubbles === false) init.bubbles = false;
              init.pointerId = pointerId;
              init.pointerType = 'touch';
              init.isPrimary = true;
              init.width = 1; init.height = 1;
              init.pressure = pressure;
              init.tangentialPressure = 0;
              init.tiltX = 0; init.tiltY = 0; init.twist = 0;
              return el.dispatchEvent(new win.PointerEvent(type, init));
            } catch (e) { return true; }
          }
          function fireTouch(type, active) {
            try {
              if (!win.Touch || !win.TouchEvent) return true;
              var touch = new win.Touch({
                identifier: pointerId, target: el,
                clientX: x, clientY: y, pageX: pageX, pageY: pageY,
                screenX: screenX, screenY: screenY,
                radiusX: 1, radiusY: 1, rotationAngle: 0,
                force: active ? 1 : 0
              });
              var list = active ? [touch] : [];
              return el.dispatchEvent(new win.TouchEvent(type, {
                bubbles: true, cancelable: true, composed: true, view: win,
                touches: list, targetTouches: list, changedTouches: [touch],
                ctrlKey: false, altKey: false, shiftKey: false, metaKey: false
              }));
            } catch (e) { return true; }
          }
          function fireMouseSequence() {
            fireMouse('mouseover', 0, true);
            fireMouse('mouseenter', 0, false);
            fireMouse('mousedown', 1, true);
            // A real tap focuses focusable elements before mouseup.
            try {
              if (el.focus && doc.activeElement !== el &&
                  (el.tabIndex >= 0 || /^(BUTTON|INPUT|SELECT|TEXTAREA|A)$/.test(el.tagName))) {
                el.focus({ preventScroll: true });
              }
            } catch (e) {}
            fireMouse('mouseup', 0, true);
            fireMouse('click', 0, true);
          }

          if (mode === 'click') {
            fireMouseSequence();
          } else {
            firePointer('pointerover', 0, 0, true);
            firePointer('pointerenter', 0, 0, false);
            var pointerOk = firePointer('pointerdown', 1, 0.5, true);
            var touchStartOk = fireTouch('touchstart', true);
            firePointer('pointerup', 0, 0, true);
            var touchEndOk = fireTouch('touchend', false);
            // Compatibility mouse events, suppressed exactly when a
            // real tap's would be (pointerdown / touch canceled).
            if (mode === 'standard' && pointerOk && touchStartOk && touchEndOk) {
              fireMouseSequence();
            }
          }
          return el.tagName || 'ok';
        })()
        """
    }

    static func textSizeAdjust(percent: Int) -> String {
        """
        (function() {
          document.documentElement.style.webkitTextSizeAdjust = '\(percent)%';
          return true;
        })()
        """
    }
}
