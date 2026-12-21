// Injected at document start. Instagram navigates with history.pushState, which
// never reaches WKNavigationDelegate, so route changes are checked here.
// `LOCKED_CODE` is prepended by the app: null for the DM view, a shortcode for
// the reel viewer. So is `APP_CSS`, the contents of app.css. Rules mirror
// Policy.swift.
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

  let fromInbox = false; // is the inbox the history entry just before this chat?
  const inChat = () => location.pathname.startsWith("/direct/t/");
  for (const name of ["pushState", "replaceState"]) {
    const original = history[name].bind(history);
    history[name] = function (state, title, to) {
      if (to === undefined || to === null) return original(state, title);
      const url = new URL(to, location.href);
      if (permitted(url)) {
        if (name === "pushState") fromInbox = location.pathname.startsWith("/direct/inbox");
        return original(state, title, to);
      }
      // A chat's back arrow can aim for the blocked home feed; go to the inbox,
      // without a reload when it is right behind us.
      if (LOCKED_CODE === null && url.pathname === "/" && inChat()) {
        return fromInbox ? history.back() : location.assign("/direct/inbox/");
      }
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

  // shortcut: reel bubbles are found by their English "Clip" icon label; match another way if non-English UI matters.
  // Off-screen messages are unmounted or kept hidden at zero size, so only
  // rendered bubbles count.
  const reelBubbles = () => [...document.querySelectorAll('[role=article] svg[aria-label="Clip"]')]
    .map(svg => svg.closest("[role=button]")).filter(b => b?.offsetHeight > 0);

  const look = document.createElement("style");
  look.textContent = APP_CSS;
  addStyle(look);

  // Reels start muted on the web; tap Instagram's own unmute button once per
  // video, so they play with sound like the app. Muting again sticks.
  const unmuted = new WeakSet();
  new MutationObserver(() => {
    for (const icon of document.querySelectorAll('svg[aria-label="Audio is muted"]')) {
      const scope = icon.closest("[role=dialog], [data-justdms-lock], article, main") || document;
      const video = scope.querySelector("video");
      if (!video || unmuted.has(video) || !icon.getClientRects().length) continue;
      unmuted.add(video);
      (icon.closest("[role=button], button") || icon.parentElement).click();
    }
  }).observe(document, { childList: true, subtree: true });

  // Taps on links to blocked pages (profiles, hashtags, ...) do nothing. Otherwise
  // Instagram draws the page even though its URL is refused, and its back
  // button then has nowhere to go. Shared posts/reels in the DM view still open.
  addEventListener("click", e => {
    const a = e.target.closest?.("a[href]");
    if (!a || a.querySelector("svg[aria-label='Back']")) return; // the viewer's close arrow, below
    const url = new URL(a.href, location.href);
    if (url.origin !== location.origin || permitted(url)) return;
    if (LOCKED_CODE === null && mediaRe.test(url.pathname)) return;
    stop(e);
  }, true);

  if (LOCKED_CODE === null) {
    // A tap's emulated hover makes Instagram reveal a message's hidden
    // React/Reply/More bar; iOS then treats the tap as a hover and drops the
    // click, so opening a reel took two taps. Cancel the emulated mouse events
    // and click the reel ourselves.
    addEventListener("touchend", e => {
      const t = e.changedTouches[0];
      if (e.touches.length || Math.abs(t.clientX - x) > 10 || Math.abs(t.clientY - y) > 10) return;
      // Same for the React/Reply/More buttons we keep showing beside shared media.
      const bubble = e.target.closest?.('[aria-label="Message actions"] [role="button"]')
        || reelBubbles().find(b => b.contains(e.target));
      if (!bubble || e.target.closest?.("[data-justdms-lock]")) return;
      e.preventDefault();
      bubble.click();
    }, opts);
    lockReelOverlays();
    swipeToCloseReelOverlays();
    swipeBackOutOfChats();
    return;
  }

  // Viewer: Instagram's own back arrow (a link to the blocked home feed) closes it.
  addEventListener("click", e => {
    if (!e.target.closest?.("a[href='/']")?.querySelector("svg[aria-label='Back']")) return;
    stop(e);
    window.webkit.messageHandlers.close.postMessage("");
  }, true);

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
      swiped = true;
    }, opts);
    addEventListener("wheel", e => { if (lockedListFor(e)) stop(e); }, opts);

    // Vertical swipes in the overlay step through the reels sent in this chat,
    // never into Instagram's recommendations: re-tap the neighbouring reel's
    // bubble in the (hidden) chat behind the overlay, which swaps the overlay
    // over to it. Nothing happens past the first or last one.
    const scrollerOf = el => {
      while (el && !(el.scrollHeight > el.clientHeight &&
                     /auto|scroll/.test(getComputedStyle(el).overflowY))) el = el.parentElement;
      return el;
    };
    // Measured from the bottom of the conversation, so it stays put while the chat scrolls.
    const pos = (el, chat) =>
      el.getBoundingClientRect().top + chat.scrollTop - chat.getBoundingClientRect().bottom;
    let current = null, swiped = false, busy = false; // current: { chat, at } of the open reel's bubble
    addEventListener("click", e => {
      const bubble = reelBubbles().find(b => b.contains(e.target)), chat = scrollerOf(bubble);
      if (chat) current = { chat, at: pos(bubble, chat) };
    }, true);
    addEventListener("touchstart", () => { swiped = false; }, opts);
    addEventListener("touchend", e => {
      const t = e.changedTouches[0], dy = t.clientY - y;
      if (!swiped || !lockedListFor(e) || Math.abs(dy) < 50 || Math.abs(dy) < Math.abs(t.clientX - x)) return;
      step(dy < 0 ? 1 : -1); // finger up = next (newer) reel, like Instagram
    }, opts);

    async function step(dir) {
      if (busy || !current?.chat.isConnected) return;
      busy = true;
      const { chat, at } = current, start = chat.scrollTop;
      try {
        for (let tries = 0, stalls = 0; tries < 20; tries++) {
          const ahead = reelBubbles().filter(b => (pos(b, chat) - at) * dir > 1)
            .sort((a, b) => (pos(a, chat) - pos(b, chat)) * dir);
          if (ahead.length) {
            ahead[0].scrollIntoView({ block: "center" });
            ahead[0].click();
            return;
          }
          const before = chat.scrollTop;
          chat.scrollTop += dir * chat.clientHeight * 0.8;
          await new Promise(r => setTimeout(r, 300));
          // At the newest message nothing more can load; give older history a moment.
          if (chat.scrollTop === before && ++stalls > (dir > 0 ? 0 : 5)) break;
        }
        chat.scrollTop = start; // none that way: leave the chat where it was
      } finally {
        busy = false;
      }
    }
  }

  // Swiping sideways on an open reel overlay closes it, like tapping its X.
  // The X leaves history alone, so history.back() would leave the chat instead.
  function swipeToCloseReelOverlays() {
    const inOverlay = e => e.target.closest?.("[data-justdms-lock]");
    let start = null;
    addEventListener("touchstart", e => {
      const t = e.touches[0];
      start = e.touches.length === 1 && inOverlay(e) ? { x: t.clientX, y: t.clientY } : null;
    }, true);
    addEventListener("touchend", e => {
      const list = start && inOverlay(e);
      if (!list) return;
      const t = e.changedTouches[0], dx = t.clientX - start.x, dy = t.clientY - start.y;
      start = null;
      if (Math.abs(dx) < 60 || Math.abs(dx) < 2 * Math.abs(dy)) return;
      // shortcut: finds the X by its English label, update if Instagram renames it.
      for (let el = list.parentElement, i = 0; el && i < 4; el = el.parentElement, i++) {
        const x = el.querySelector('svg[aria-label="Close"]')?.closest('[role="button"]');
        if (x) return x.click();
      }
    }, true);
  }

  // iOS-style back: drag right from the left edge of a chat to return to the inbox.
  function swipeBackOutOfChats() {
    let start = null;
    addEventListener("touchstart", e => {
      const t = e.touches[0];
      start = e.touches.length === 1 && t.clientX < 30 && location.pathname.startsWith("/direct/t/")
        && !e.target.closest?.("[data-justdms-lock]") ? { x: t.clientX, y: t.clientY } : null;
    }, true);
    addEventListener("touchend", e => {
      if (!start) return;
      const t = e.changedTouches[0], dx = t.clientX - start.x, dy = t.clientY - start.y;
      start = null;
      if (dx < 80 || dx < 2 * Math.abs(dy)) return;
      document.querySelector('[data-pagelet="IGDInboxHeaderOffMsys"] svg[aria-label="Back"]')
        ?.closest('[role="button"]')?.click();
    }, true);
  }
})();
