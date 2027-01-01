// Read-only fragments. Voting credentials and form state never leave the current page.
(() => {
  const label = document.querySelector("[data-activity]");
  const clock = document.querySelector("[data-countdown]");
  if (!label || !clock) return;
  const strip = clock.closest(".sitting-strip");
  const warningSeconds = 3 * 60;
  // The home edition carries its own clock, gallery and latest decree in one read.
  const home = !!document.getElementById("ministry-activity");
  const offline = document.getElementById("activity-offline");
  const boardID = home ? "ministry-activity" : "sitting-board";
  let board = document.getElementById(boardID);
  let refreshAt;
  let deadline;
  let refreshTimer;
  let tickTimer;
  let busy = false;
  let failures = 0;
  let lastVersion;

  function tick() {
    clearTimeout(tickTimer);
    if (document.hidden || !deadline) return;
    const seconds = Math.max(0, Math.ceil((deadline - performance.now()) / 1000));
    strip.classList.toggle("closing-soon", seconds > 0 && seconds <= warningSeconds);
    clock.textContent = [Math.floor(seconds / 60), seconds % 60]
      .map(n => String(n).padStart(2, "0")).join(":");
    if (seconds) tickTimer = setTimeout(tick, 1000);
  }

  function display(next) {
    const interval = Number(next.dataset.next) - Number(next.dataset.now);
    if (!(interval > 0 && interval <= 900) || !next.dataset.headline) throw new Error("Invalid sitting");
    const now = performance.now();
    deadline = now + interval * 1000;
    const milestone = Number(next.dataset.refreshAt) - Number(next.dataset.now);
    refreshAt = milestone > 0 && milestone < interval ? now + milestone * 1000 : deadline;
    if (offline) offline.hidden = true;
    label.textContent = next.dataset.headline;
    tick();
    if (!board || board === next || board.innerHTML === next.innerHTML) return;
    let target;
    const active = document.activeElement;
    if (board.contains(active)) {
      if (!home) return;
      // Back navigation can restore focus to a ballot that has since closed.
      // Keep the same action in its own panel, or focus the heading if it expired.
      const panel = [".sitting-now", ".sitting-next", ".latest-order", ".case-file"]
        .find(selector => active.closest(selector));
      const replacement = panel && next.querySelector(panel);
      const href = active.getAttribute("href");
      if (replacement && href) {
        target = Array.from(replacement.querySelectorAll("a[href]"))
          .find(link => link.getAttribute("href") === href);
      }
      target ??= (replacement || next).querySelector("h2");
    }
    board.replaceWith(next);
    board = next;
    target?.focus({ preventScroll: true });
  }

  async function read(path) {
    const response = await fetch(path, {
      credentials: "omit", mode: "same-origin", redirect: "error", cache: "no-store",
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) throw new Error("Register unavailable");
    return new DOMParser().parseFromString(await response.text(), "text/html");
  }

  function isLatestRegister() {
    // The GET form sends ?q= when the user clears the field. Keep real searches and archive pages pinned.
    for (const [key, value] of new URLSearchParams(location.search)) {
      if (key !== "q" || value.trim()) return false;
    }
    return true;
  }

  async function refreshRecord(next) {
    const path = location.pathname;
    const detail = /^\/decrees\/\d+$/.test(path);
    const selector = detail ? "article.decree" :
      path === "/decrees" && isLatestRegister() ? "#decree-results" : null;
    if (!selector) return;
    const current = document.querySelector(selector);
    if (!current || current.contains(document.activeElement)) return;
    // A filing may close without an order, so watch the file itself while it is pending.
    const pending = detail && current.querySelector(".citizen-motion form[method=get]");
    // A filing can appear or close without adding a decision. Include docket links
    // but ignore the changing countdown and delay labels.
    const version = Array.from(next.querySelectorAll('a[href^="/decrees/"]'), link => {
      const state = link.closest("#recent-decisions") ? "issued" : "pending";
      return state + ":" + link.getAttribute("href");
    }).join("|");
    if (!pending && version === lastVersion) return;
    const replacement = (await read(path)).querySelector(selector);
    if (!replacement || current.contains(document.activeElement) || document.hidden) return;
    if (detail) {
      if (replacement.id !== current.id) return;
      for (const section of current.querySelectorAll(".citizen-motion")) {
        if (section.querySelector("details[open]")) {
          const details = replacement.querySelector("#" + CSS.escape(section.id) + " details");
          if (details) details.open = true;
        }
      }
    }
    if (!current.isEqualNode(replacement)) current.replaceWith(replacement);
    lastVersion = version;
  }

  function schedule(wait) {
    clearTimeout(refreshTimer);
    if (!busy && !document.hidden) refreshTimer = setTimeout(refresh, wait);
  }

  async function refresh() {
    if (busy || document.hidden) return;
    busy = true;
    try {
      const next = (await read(home ? "/ministry/activity" : "/sittings/live")).getElementById(boardID);
      if (document.hidden) return;
      if (!next) throw new Error("Missing board");
      display(next);
      failures = 0;
      // Keep the verified sitting clock running if the separate register read fails.
      try {
        if (!home) await refreshRecord(next);
      } catch {
        // Leave the current document in place and retry on the next board refresh.
      }
    } catch {
      if (offline) offline.hidden = false;
      if (++failures > 1 || !deadline || performance.now() >= deadline) {
        label.textContent = "Awaiting the Clerk’s return";
        if (!deadline || performance.now() >= deadline) {
          deadline = undefined;
          strip.classList.remove("closing-soon");
          clock.textContent = "—";
        }
      }
    } finally {
      busy = false;
      const remaining = refreshAt ? refreshAt - performance.now() : 0;
      schedule(failures ? Math.min(300000, 15000 * 2 ** failures) : Math.min(30000, Math.max(1000, remaining + 1000)));
    }
  }

  document.addEventListener("visibilitychange", () => {
    clearTimeout(tickTimer);
    schedule(0);
  });
  window.addEventListener("online", () => schedule(0));
  window.addEventListener("pageshow", event => { if (event.persisted) schedule(0); });
  if (board?.dataset.now) display(board);
  schedule(refreshAt ? Math.min(30000, refreshAt - performance.now() + 1000) : 0);
})();
