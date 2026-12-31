// Loaded only on the live index between ballots. A normal navigation lets the
// server check participation and issue the form and its cookie together.
(() => {
  const message = document.querySelector("[data-awaiting-ballot] [data-availability-message]");
  if (!message) return;
  const interval = 30_000;
  const lastClosedDay = Number(message.dataset.lastClosedDay ?? 0);
  const waiting = message.textContent;
  let delay = interval;
  let timer;
  let checking = false;
  message.hidden = false;

  // Avoid repeating the same announcement in the status region on every check.
  function announce(text) {
    if (message.textContent !== text) message.textContent = text;
  }

  function schedule(wait) {
    window.clearTimeout(timer);
    if (!document.hidden && !checking) timer = window.setTimeout(check, wait);
  }

  async function check() {
    if (checking || document.hidden) return;
    checking = true;
    try {
      const response = await fetch("/consultations/availability", {
        credentials: "omit", mode: "same-origin", cache: "no-store", redirect: "error",
        signal: AbortSignal.timeout(15_000),
      });
      if (response.status === 200) {
        const { day } = await response.json();
        if (!Number.isSafeInteger(day) || day <= lastClosedDay) {
          throw new Error("Invalid ballot notice");
        }
        if (!document.hidden) window.location.reload();
        return;
      }
      if (response.status !== 204) throw new Error("Unexpected ballot response");
      delay = interval;
      announce(waiting);
    } catch {
      delay = Math.min(delay * 2, 120_000);
      announce("The Clerk could not reach the register. Another check will follow.");
    } finally {
      checking = false;
    }
    schedule(delay);
  }

  document.addEventListener("visibilitychange", () => schedule(0));
  window.addEventListener("online", () => schedule(0));
  window.addEventListener("pageshow", event => { if (event.persisted) schedule(0); });
  schedule(interval);
})();
