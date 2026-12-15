// Injected at document start. Instagram navigates with history.pushState, which
// never reaches WKNavigationDelegate, so route changes are checked here.
// `LOCKED_CODE` is prepended by the app: null for the DM view, a shortcode for
// the reel viewer. Rules mirror Policy.swift.
(() => {
  const allowed = [
    "/direct", "/accounts/login", "/accounts/onetap", "/accounts/password",
    "/accounts/suspended", "/accounts/logout", "/challenge", "/auth_platform",
    "/two_factor", "/consent", "/terms/unblock",
  ];
  const mediaRe = /^(?:\/[A-Za-z0-9._]+)?\/(?:reel|reels|p|tv)\/([A-Za-z0-9_-]+)\/?$/;

  function permitted(url) {
    if (url.origin !== location.origin) return false;
    const p = url.pathname;
    if (LOCKED_CODE !== null) {
      const m = p.match(mediaRe);
      return !!m && m[1] === LOCKED_CODE;
    }
    return allowed.some(a => p === a || p.startsWith(a + "/"));
  }

  const report = url =>
    window.webkit.messageHandlers.route.postMessage(url.href);

  for (const name of ["pushState", "replaceState"]) {
    const original = history[name].bind(history);
    history[name] = function (state, title, to) {
      if (to === undefined || to === null) return original(state, title);
      const url = new URL(to, location.href);
      if (permitted(url)) return original(state, title, to);
      // In the reel viewer, silently refuse (this is what swiping to the next
      // reel does). In the DM view, let the app decide what to do with it.
      if (LOCKED_CODE === null) report(url);
    };
  }
  addEventListener("popstate", e => {
    const url = new URL(location.href);
    if (!permitted(url)) { e.stopImmediatePropagation(); report(url); }
  }, true);

  let x = 0, y = 0;
  const opts = { capture: true, passive: false };
  const stop = e => { e.preventDefault(); e.stopImmediatePropagation(); };
  const vertical = e => {
    const t = e.touches[0];
    return e.touches.length > 1 || Math.abs(t.clientY - y) >= Math.abs(t.clientX - x);
  };
  addEventListener("touchstart", e => {
    x = e.touches[0].clientX; y = e.touches[0].clientY;
  }, opts);

  if (LOCKED_CODE === null) {
    lockReelOverlays();
    return;
  }

  // Reel viewer: kill vertical scrolling. Horizontal stays on for carousels.
  addEventListener("touchmove", e => { if (vertical(e)) stop(e); }, opts);
  addEventListener("wheel", stop, opts);
  addEventListener("keydown", e => {
    if (["ArrowDown", "ArrowUp", "PageDown", "PageUp", " ", "Home", "End"].includes(e.key)) stop(e);
  }, opts);

  const style = document.createElement("style");
  style.textContent = `
    html, body { overflow: hidden !important; overscroll-behavior: none !important; }
    * { scroll-snap-type: none !important; touch-action: pan-x !important; }
  `;
  addStyle(style);

  function addStyle(el) {
    const add = () => document.documentElement.appendChild(el);
    document.documentElement ? add() : addEventListener("DOMContentLoaded", add);
  }

  // A reel tapped in a chat does NOT change the URL: Instagram draws an overlay
  // on the DM page holding the sent reel plus recommended ones, in a vertical
  // scroll-snap list. Find any such list and pin it to the reel it opened on.
  function lockReelOverlays() {
    const ATTR = "data-justdms-lock";
    const pins = new WeakMap(); // list element -> index it is pinned to, or null

    const style = document.createElement("style");
    style.textContent =
      `[${ATTR}] { overflow-y: hidden !important; overscroll-behavior: none !important; }`;
    addStyle(style);

    const pin = list => {
      if (pins.get(list) === null && list.clientHeight > 0) {
        pins.set(list, Math.round(list.scrollTop / list.clientHeight));
      }
    };
    const scan = () => {
      for (const video of document.querySelectorAll("video")) {
        for (let el = video.parentElement; el && el !== document.body; el = el.parentElement) {
          if (el.hasAttribute(ATTR)) break;
          if (!/^(y|block|both)\b/.test(getComputedStyle(el).scrollSnapType)) continue;
          el.setAttribute(ATTR, "");
          pins.set(el, null);
          // Give Instagram a moment to position the list on the tapped reel.
          setTimeout(() => pin(el), 500);
          break;
        }
      }
    };
    new MutationObserver(scan).observe(document, {
      childList: true, subtree: true, attributes: true, attributeFilter: ["class", "style"],
    });

    // Catches everything that isn't a finger: autoplay-next, scrollIntoView, etc.
    addEventListener("scroll", e => {
      const list = e.target, index = pins.get(list);
      if (typeof index !== "number" || list.clientHeight === 0) return;
      const top = index * list.clientHeight;
      if (Math.abs(list.scrollTop - top) > 1) list.scrollTop = top;
    }, true);

    const lockedListFor = e => e.target.closest?.(`[${ATTR}]`);
    addEventListener("touchstart", e => {
      const list = lockedListFor(e);
      if (list) pin(list);
    }, opts);
    addEventListener("touchmove", e => {
      const list = lockedListFor(e);
      if (!list || !vertical(e)) return;
      // Let things that scroll on their own inside a reel (long captions) scroll.
      for (let el = e.target; el && el !== list; el = el.parentElement) {
        if (el.scrollHeight > el.clientHeight + 1 &&
            /auto|scroll/.test(getComputedStyle(el).overflowY)) return;
      }
      stop(e);
    }, opts);
    addEventListener("wheel", e => { if (lockedListFor(e)) stop(e); }, opts);
  }
})();
