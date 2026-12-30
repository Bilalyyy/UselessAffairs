// Refresh only the closed case. The next ballot, its credential and any
// selection the citizen has already made must survive publication.
(() => {
  let card = document.querySelector(".case-progress[data-case-day]");
  const day = card?.dataset.caseDay;
  if (!day || !/^\d+$/.test(day) || !card.hasAttribute("data-pending")) return;

  const interval = 60_000;
  let delay = interval;
  let timer;
  let fetching = false;

  function schedule(wait) {
    window.clearTimeout(timer);
    if (!document.hidden && !fetching) timer = window.setTimeout(refresh, wait);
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
      if (next?.dataset.caseDay !== day || !next.querySelector('[aria-current="step"]') ||
          (!next.hasAttribute("data-pending") && !next.hasAttribute("data-suspended") && !next.querySelector(".case-status a"))) {
        throw new Error("Unexpected case");
      }
      if (!card.isEqualNode(next)) {
        card.replaceWith(next);
        card = next;
      }
      if (!card.hasAttribute("data-pending")) {
        document.removeEventListener("visibilitychange", visibilityChanged);
        return;
      }
      delay = interval;
    } catch {
      // Preserve the last confirmed milestone through a cold start or network failure.
      delay = Math.min(delay * 2, 300_000);
    } finally {
      fetching = false;
    }
    schedule(delay);
  }

  function visibilityChanged() { schedule(0); }
  document.addEventListener("visibilitychange", visibilityChanged);
  schedule(delay);
})();
