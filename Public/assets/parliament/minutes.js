// The server releases the same lines to everyone. Never download the rest of the debate early.
(() => {
  const house = document.querySelector("[data-house][data-refresh]");
  if (!house) return;
  const gallery = house.dataset.galleryWait !== undefined;
  const list = house.querySelector("ol");
  const galleryPath = "/parliament/" + house.dataset.house + "/gallery";
  const notices = [
    "The Motion has taken the floor. The Opposition has asked for it back.",
    "Both sides have now agreed that the other side is mistaken.",
    "The Clerk is checking whether the reply requires a reply.",
    "The Clerk is waiting for the Speaker to have the last word.",
  ];
  let timer;
  let busy = false;

  function announce(count) {
    if (!notices[count - 1]) return;
    house.dataset.galleryWait = String(count);
    const status = house.querySelector("#voice-status");
    const live = "The House is in session. The 3D presentation will appear here.";
    if (status.textContent !== live) status.textContent = live;
    house.querySelector("#voice-wait p").textContent = notices[count - 1];
  }

  if (gallery) announce(Number(house.dataset.galleryWait));

  function closeAdmission(message) {
    delete house.dataset.refresh;
    house.querySelector("#voice-wait").hidden = true;
    house.querySelector("#voice-status").textContent = message;
  }

  function updateAdmission(next, count, ready) {
    if (ready) {
      // Reopen the same URL once to receive the player and its recording-specific CSP.
      delete house.dataset.refresh;
      window.location.reload();
      return;
    }
    if (!next.dataset.refresh) {
      closeAdmission(next.querySelector(".house-notice")?.textContent ||
        "The House has adjourned. The written record remains available.");
    } else if (count > Number(house.dataset.galleryWait)) {
      announce(count);
    }
  }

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
      if (gallery && (response.status === 404 || response.status === 410)) {
        closeAdmission("This sitting is no longer available.");
        return;
      }
      if (response.status !== 200) return;
      const page = new DOMParser().parseFromString(await response.text(), "text/html");
      const next = page.querySelector("[data-house]");
      if (document.hidden || next?.dataset.house !== house.dataset.house) return;
      const lines = next.querySelectorAll("ol > li");
      const replay = next.querySelector(".house-replay");
      const ready = lines.length === 5 && replay?.getAttribute("href") === galleryPath;
      if (gallery) {
        delay = Number(next.dataset.refresh) || 30;
        updateAdmission(next, lines.length, ready);
        return;
      }
      if (lines.length < list.children.length) return;
      const notice = house.querySelector(".house-notice");
      const message = next.querySelector(".house-notice");
      if (message && !notice) return;
      if ((notice && !message) || !next.dataset.refresh || next.dataset.adjourned) {
        house.querySelector(".house-bar strong").replaceWith(next.querySelector(".house-bar strong"));
        if (message) notice.textContent = message.textContent;
        else notice?.remove();
      }
      if (ready && !house.querySelector(".house-replay")) {
        list.before(replay);
      }
      const audio = house.querySelector(".house-audio");
      const nextAudio = next.querySelector(".house-audio");
      if (!nextAudio) audio?.remove();
      else if (!audio && lines.length === 5) list.before(nextAudio);
      else if (audio && audio.textContent !== nextAudio.textContent) audio.textContent = nextAudio.textContent;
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
