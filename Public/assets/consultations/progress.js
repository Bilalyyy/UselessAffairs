// Refresh only the closed case. Never replace the ballot or its credentials.
(() => {
  let card = document.querySelector(".case-progress[data-case-day]");
  const day = card?.dataset.caseDay;
  if (!day || !/^\d+$/.test(day) || !card.hasAttribute("data-pending")) return;

  const interval = 60_000;
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const current = '.case-track li[aria-current="step"]';
  const minimumStepTime = 9_000;
  let stepTimer, finishReplay;
  let holdUntil = performance.now() + minimumStepTime;
  let serverHTML = card.innerHTML;
  let delay = interval;
  let fetching = false;
  let timer, tickTimer, noteTimer;
  let caseClock, galleryClock;
  let noteIndex = 0;

  // The server supplies completed milestones, not a stream of transient
  // messages. A newer snapshot continues from the step actually on screen.
  function present(next) {
    window.clearTimeout(stepTimer);
    const steps = [...next.querySelectorAll(".case-track li")];
    const target = steps.indexOf(next.querySelector(current));
    const message = next.querySelector('.case-status [role="status"]');
    const official = message.textContent;
    let index = [...card.querySelectorAll(".case-track li")].indexOf(card.querySelector(current));
    next.setAttribute("data-live", "");

    function show(position) {
      next.querySelector(current).removeAttribute("aria-current");
      steps[position].setAttribute("aria-current", "step");
      message.textContent = position === target ? official : steps[position].dataset.record;
      next.toggleAttribute("data-replaying", position < target);
    }

    function finish() {
      window.clearTimeout(stepTimer);
      finishReplay = undefined;
      show(target);
      if (!next.hasAttribute("data-pending")) stopWatching();
    }

    function advance() {
      const now = performance.now();
      if (document.hidden || reducedMotion.matches || next.hasAttribute("data-suspended") ||
          index < 0 || index >= target) return finish();
      if (now >= holdUntil) {
        index += 1;
        holdUntil = now + minimumStepTime;
      }

      // Never invent an intermediate status if an older server omits its record.
      if (index === target || !steps[index].dataset.record) return finish();
      show(index);
      finishReplay = finish;
      stepTimer = window.setTimeout(advance, holdUntil - now);
    }

    // The decree link is available immediately, even during a catch-up.
    advance();
    const galleryFocused = document.activeElement?.matches(".case-gallery a");
    card.replaceWith(next);
    card = next;
    if (galleryFocused) card.querySelector(".case-gallery a")?.focus({ preventScroll: true });
  }

  function rotate() {
    window.clearTimeout(noteTimer);
    const notes = card.querySelectorAll(".case-minute span");
    if (notes.length < 2 || document.hidden || reducedMotion.matches) return;
    notes.forEach((note, index) => note.setAttribute("aria-hidden", String(index !== noteIndex)));
    noteTimer = window.setTimeout(function nextNote() {
      noteIndex = (noteIndex + 1) % notes.length;
      rotate();
    }, 25_000);
  }

  function duration(seconds) {
    const fields = [Math.floor(seconds / 60) % 60, seconds % 60];
    if (seconds >= 3600) fields.unshift(Math.floor(seconds / 3600));
    return fields.map(n => String(n).padStart(2, "0")).join(":");
  }

  function syncClock(serverTime) {
    window.clearTimeout(tickTimer);
    const now = performance.now();
    function read(selector) {
      const element = card.querySelector(selector);
      const offset = Number(element?.dataset.at) - Number(serverTime);
      if (Number.isFinite(offset)) return { element, deadline: now + offset * 1000 };
    }
    caseClock = read(".case-clock");
    galleryClock = read('.case-gallery [role="timer"]');
    updateClock();
  }

  function renderClock(clock, expired) {
    if (!clock) return false;
    const { element, deadline } = clock;
    const elapsed = element.hasAttribute("data-elapsed");
    const remaining = (deadline - performance.now()) / 1000;
    element.hidden = false;
    // Only a server response can confirm access, even when the timer reaches zero.
    if (!elapsed && remaining <= 0) {
      element.textContent = expired;
      return false;
    }
    const seconds = elapsed ? Math.floor(-remaining) : Math.ceil(remaining);
    element.textContent = element.dataset.label + " " + duration(Math.max(0, seconds));
    return true;
  }

  function updateClock() {
    if (document.hidden) return;
    const countingCase = renderClock(caseClock, "Awaiting confirmation");
    const countingGallery = renderClock(galleryClock, "Checking gallery access…");
    if (countingCase || countingGallery) tickTimer = window.setTimeout(updateClock, 1000);
  }

  function schedule(wait) {
    window.clearTimeout(timer);
    if (document.hidden || fetching || !card.hasAttribute("data-pending")) return;
    const now = performance.now();
    if (wait > 0 && caseClock) {
      const remaining = caseClock.deadline - now;
      // Check just after the scheduled wake. Allow a short grace period for
      // the worker to commit a sealed decree before returning to normal polling.
      if (remaining > 0) wait = Math.min(wait, remaining + 1000);
      else if (card.hasAttribute("data-sealed") && remaining > -60_000) {
        wait = wait === interval ? 5000 : 15_000;
      }
    }
    // Opening is a fixed time. Live and replay follow the normal minute checks.
    if (galleryClock && galleryClock.deadline > now) wait = Math.min(wait, galleryClock.deadline - now);
    timer = window.setTimeout(refresh, wait);
  }

  async function refresh() {
    if (fetching || document.hidden) return;
    fetching = true;
    try {
      const response = await fetch("/consultations/" + day + "/progress", {
        credentials: "omit", mode: "same-origin", redirect: "error", cache: "no-store",
        signal: AbortSignal.timeout(15_000),
      });
      if (!response.ok) throw new Error("Progress unavailable");
      const fragment = new DOMParser().parseFromString(await response.text(), "text/html");
      const next = fragment.querySelector(".case-progress[data-case-day]");
      if (next?.dataset.caseDay !== day || !next.querySelector(current) ||
          !next.querySelector('.case-status [role="status"]') ||
          (!next.hasAttribute("data-pending") && !next.hasAttribute("data-suspended") && !next.querySelector(".case-status a"))) {
        throw new Error("Unexpected case");
      }
      // Compare server markup before local timers and note rotation modify it.
      if (serverHTML !== next.innerHTML) {
        const markup = next.innerHTML;
        present(next);
        serverHTML = markup;
        noteIndex = 0;
        rotate();
      }
      syncClock(next.dataset.caseNow);
      if (!card.hasAttribute("data-pending")) return;
      delay = interval;
    } catch {
      // Preserve the last confirmed milestone through a cold start or network failure.
      delay = Math.min(delay * 2, 300_000);
      if (galleryClock && galleryClock.deadline <= performance.now()) {
        galleryClock.element.textContent = "Gallery access unconfirmed. Retrying shortly.";
      }
    } finally {
      fetching = false;
    }
    schedule(delay);
  }

  function visibilityChanged() {
    window.clearTimeout(tickTimer);
    updateClock();
    motionChanged();
    schedule(0);
  }
  function motionChanged() {
    if (document.hidden || reducedMotion.matches) finishReplay?.();
    rotate();
  }
  // Publication stops polling immediately. Keep observing visibility and
  // motion preferences until the last confirmed milestone is on screen.
  function stopWatching() {
    document.removeEventListener("visibilitychange", visibilityChanged);
    window.removeEventListener("pageshow", restored);
    window.removeEventListener("online", reconnected);
    reducedMotion.removeEventListener("change", motionChanged);
  }
  function restored(event) { if (event.persisted) visibilityChanged(); }
  function reconnected() { schedule(0); }
  document.addEventListener("visibilitychange", visibilityChanged);
  window.addEventListener("pageshow", restored);
  window.addEventListener("online", reconnected);
  reducedMotion.addEventListener("change", motionChanged);
  rotate();
  syncClock(card.dataset.caseNow);
  schedule(delay);
})();
