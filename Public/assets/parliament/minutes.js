// The server releases the same lines to everyone. Never download the rest of the debate early.
(() => {
  const house = document.querySelector("[data-house][data-refresh]");
  if (!house) return;
  const list = house.querySelector("ol");
  let timer;
  let busy = false;

  function schedule(seconds) {
    clearTimeout(timer);
    if (house.dataset.refresh && !document.hidden && !busy) {
      timer = setTimeout(refresh, Math.max(1, seconds) * 1000);
    }
  }

  async function refresh() {
    if (document.hidden || busy) return;
    busy = true;
    let delay = 30;
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 10000);
    try {
      const response = await fetch("/parliament/" + house.dataset.house + "/minutes", {
        cache: "no-store", credentials: "omit", mode: "same-origin", redirect: "error",
        signal: controller.signal
      });
      if (response.status !== 200) return;
      const page = new DOMParser().parseFromString(await response.text(), "text/html");
      const next = page.querySelector("[data-house]");
      if (document.hidden || next?.dataset.house !== house.dataset.house) return;
      const lines = next.querySelectorAll("ol > li");
      if (lines.length < list.children.length) return;
      const notice = house.querySelector(".house-notice");
      const message = next.querySelector(".house-notice");
      if (message && !notice) return;
      if ((notice && !message) || !next.dataset.refresh || next.dataset.adjourned) {
        house.querySelector(".house-bar strong").replaceWith(next.querySelector(".house-bar strong"));
        if (message) notice.textContent = message.textContent;
        else notice?.remove();
      }
      const replay = next.querySelector(".house-replay");
      if (lines.length === 5 && replay?.getAttribute("href") === "/parliament/" + house.dataset.house + "/gallery" &&
          !house.querySelector(".house-replay")) {
        list.before(replay);
      }
      const audio = house.querySelector(".house-audio");
      const pending = next.querySelector(".house-audio");
      if (pending && !audio && lines.length === 5) list.before(pending);
      if (!pending) audio?.remove();
      list.append(...Array.from(lines).slice(list.children.length));
      if (!next.dataset.refresh || next.dataset.adjourned) {
        const cost = next.querySelector(".house-cost");
        const previous = house.querySelector(".house-cost");
        if (cost && lines.length === 5) {
          if (!previous) list.after(cost);
          else if (previous.textContent !== cost.textContent) previous.replaceWith(cost);
        }
      }
      if (!next.dataset.refresh) {
        delete house.dataset.refresh;
      } else {
        house.dataset.refresh = next.dataset.refresh;
        delay = Number(house.dataset.refresh) || 30;
      }
    } catch {
      // A missed transmission leaves the last received record readable.
    } finally {
      clearTimeout(timeout);
      busy = false;
      schedule(delay);
    }
  }

  document.addEventListener("visibilitychange", () => schedule(1));
  window.addEventListener("online", () => schedule(1));
  window.addEventListener("pageshow", event => { if (event.persisted) schedule(1); });
  schedule(Number(house.dataset.refresh));
})();
