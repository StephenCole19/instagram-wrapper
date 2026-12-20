// DM view only. Reads the inbox and the open chat out of Instagram's page and
// posts them to the app, which draws them natively. The page stays the source
// of truth: native actions (open a chat, send, open a reel) are performed on it
// through `window.justdms`. Hooks are ARIA roles, data-pagelet names and English
// icon labels, like app.css.
(() => {
  const text = el => (el?.textContent || "").trim();
  const src = img => (img && /^https?:/.test(img.currentSrc || img.src) ? img.currentSrc || img.src : null);
  // Text-holding elements, minus icon buttons' hidden labels (e.g. "Back").
  const leaves = root => [...(root?.querySelectorAll("span, h1, h2") || [])]
    .filter(s => !s.querySelector("span, div, h1, h2") && text(s) && !s.closest("[role=button]:has(svg):not(:has(img))"));

  function inboxRows() {
    return [...document.querySelectorAll("[role=button]")].filter(e => {
      const r = e.getBoundingClientRect();
      return r.height >= 60 && r.height <= 90 && r.width > 300 && e.querySelector("img") && e.querySelector("abbr, [data-visualcompletion=ignore]");
    });
  }

  function readInbox() {
    const nav = document.querySelector("[role=navigation]");
    const account = text(leaves(nav?.querySelector("[role=button]:has(svg[aria-label='Down chevron icon'])"))[0]);
    const rows = inboxRows().map(row => {
      const ls = leaves(row);
      const sub = row.querySelector("[data-visualcompletion=ignore]");
      const title = ls[0];
      return {
        title: text(title),
        subtitle: leaves(sub || row).filter(s => s !== title && !s.closest("abbr") && text(s) !== "·").map(text).join(" "),
        time: text(row.querySelector("abbr")),
        unread: [...row.querySelectorAll("span")].some(s => {
          const r = s.getBoundingClientRect();
          return r.width === 8 && r.height === 8;
        }),
        avatars: [...row.querySelectorAll("img")].map(src).filter(Boolean).slice(0, 2),
      };
    });
    return { account, rows };
  }

  let nextId = 1;
  const idOf = el => el.dataset.justdmsId || (el.dataset.justdmsId = String(nextId++));

  function readChat() {
    const list = document.querySelector("[data-pagelet=IGDMessagesList]");
    const header = document.querySelector("[data-pagelet=IGDInboxHeaderOffMsys]");
    if (!list || !header) return null;
    const hl = leaves(header);
    const items = [];
    const mid = innerWidth / 2;
    for (const el of list.querySelectorAll("[role=article], span")) {
      if (el.matches("span")) {
        // Day/time separators sit between message groups, outside any group.
        if (!el.closest("[role=group]") && !el.closest("[role=article]") && !el.querySelector("span") && text(el)) {
          items.push({ id: "t" + idOf(el), kind: "time", text: text(el), outgoing: false });
        }
        continue;
      }
      const r = el.getBoundingClientRect();
      const group = el.closest("[role=group]");
      const name = group && leaves(group).find(s => !s.closest("[role=article]") && getComputedStyle(s).fontSize === "12px");
      const bubble = el.querySelector("[role=presentation]");
      const imgs = [...el.querySelectorAll("img")].filter(i => i.getBoundingClientRect().width > 60);
      const big = imgs.sort((a, b) => b.getBoundingClientRect().width - a.getBoundingClientRect().width)[0];
      const post = el.querySelector("a[href*='/p/'], a[href*='/reel/']");
      items.push({
        id: idOf(el),
        kind: "message",
        outgoing: (r.left + r.right) / 2 > mid,
        sender: name ? text(name) : null,
        text: bubble ? bubble.innerText.trim() : (imgs.length ? null : el.innerText.trim() || null),
        image: src(big),
        reel: !!el.querySelector("svg[aria-label=Clip]"),
        post: !!post,
        // Skip screen-reader labels like "Open post from …" and repeats.
        caption: post ? [...new Set(leaves(el).map(text).filter(t => t.length > 2 && !/^Open /.test(t)))].slice(0, 2).join(" — ") : null,
      });
    }
    return {
      title: text(hl[0]),
      subtitle: hl[1] ? text(hl[1]) : null,
      avatar: src(header.querySelector("img")),
      items,
    };
  }

  let last = "", pending = false;
  function report() {
    pending = false;
    const path = location.pathname;
    const state = {
      path,
      overlay: !!document.querySelector("[data-justdms-lock]"),
      inbox: path.startsWith("/direct/inbox") ? readInbox() : null,
      chat: path.startsWith("/direct/t/") ? readChat() : null,
    };
    const json = JSON.stringify(state);
    if (json !== last) {
      last = json;
      window.webkit.messageHandlers.native.postMessage(json);
    }
  }
  const schedule = () => { if (!pending) { pending = true; setTimeout(report, 120); } };
  new MutationObserver(schedule).observe(document, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["src", "style"] });
  addEventListener("popstate", schedule);
  for (const name of ["pushState", "replaceState"]) {
    const original = history[name];
    history[name] = function (...args) { const r = original.apply(this, args); schedule(); return r; };
  }

  const wait = ms => new Promise(r => setTimeout(r, ms));
  window.justdms = {
    openThread(index, title) {
      const rows = inboxRows();
      const row = rows.find(r => text(leaves(r)[0]) === title) || rows[index];
      if (!row) return false;
      row.click();
      return true;
    },
    back() {
      document.querySelector("[data-pagelet=IGDInboxHeaderOffMsys] svg[aria-label=Back]")?.closest("[role=button]")?.click();
    },
    async send(message) {
      const box = document.querySelector("[data-pagelet=IGDComposerForCannes] [contenteditable=true]");
      if (!box) return false;
      box.focus();
      document.execCommand("insertText", false, message);
      for (let i = 0; i < 20; i++) {
        const send = document.querySelector("[data-pagelet=IGDComposerForCannes] [role=button]:has(svg[aria-label=Send])");
        if (send) { send.click(); return true; }
        await wait(50);
      }
      return false;
    },
    tap(id) {
      const el = document.querySelector(`[role=article][data-justdms-id="${CSS.escape(id)}"]`);
      if (!el) return false;
      const target = el.querySelector("a[href*='/p/'], a[href*='/reel/']") ||
        el.querySelector("svg[aria-label=Clip]")?.closest("[role=button]") || el.querySelector("[role=button]") || el;
      target.click();
      return true;
    },
  };
  schedule();
})();
