import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/parliament/minutes.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

test("Escape activates the visible gallery exit once, independently of the 3D player", () => {
  const url = new URL("gallery-exit.js", source);
  const exit = {
    clicks: 0,
    click() { this.clicks++; },
    setAttribute(name, value) { this[name] = value; },
  };
  const events = {};
  new Script(readFileSync(url, "utf8"), { filename: url.pathname }).runInNewContext({
    document: { getElementById: id => id === "gallery-exit" ? exit : null },
    window: { addEventListener(name, handler) { events[name] = handler; } },
  });
  assert.equal(exit["aria-keyshortcuts"], "Escape");
  events.keydown({ key: " " });
  events.keydown({ key: "Escape", defaultPrevented: true });
  assert.equal(exit.clicks, 0);
  events.keydown({ key: "Escape" });
  events.keydown({ key: "Escape", repeat: true });
  assert.equal(exit.clicks, 1);
});

function minutes(lines = [], refresh, day = "42") {
  const record = {
    dataset: { house: day, refresh },
    notice: lines.length ? null : {
      textContent: refresh ? "Waiting" : "No sitting",
      remove() { record.notice = null; },
    },
    list: {
      children: lines,
      append(...items) { lines.push(...items); },
      after(cost) { assert.equal(record.cost, undefined); record.cost = cost; },
      before(item) {
        if (item === record.audio) return;
        if (item.isAudio) { record.audio = item; return; }
        assert.equal(record.replay, undefined);
        record.replay = item;
      },
    },
    status: {
      text: refresh ? (lines.length ? "Live" : "Waiting") : (lines.length ? "Adjourned" : "No sitting"),
      replaceWith(next) { record.status.text = next.text; },
    },
    querySelector(selector) {
      return {
        ol: record.list,
        ".house-replay": record.replay,
        ".house-cost": record.cost,
        ".house-audio": record.audio,
        ".house-notice": record.notice,
        ".house-bar strong": record.status,
      }[selector];
    },
    querySelectorAll() { return lines; },
  };
  return record;
}

function openGallery(admission = false) {
  const house = minutes([], "15");
  if (admission) {
    house.dataset.galleryWait = "0";
    house.waiting = { hidden: false, note: {} };
    house.querySelector = selector => ({
      "#voice-status": house.status, "#voice-wait": house.waiting, "#voice-wait p": house.waiting.note,
    })[selector];
  }
  const events = {};
  const addEventListener = (name, callback) => { events[name] = callback; };
  const document = { hidden: false, querySelector: () => house, addEventListener };
  const page = { house, document, events, reloads: 0 };
  script.runInNewContext({
    document, window: { addEventListener, location: { reload() { page.reloads++; } } }, AbortController,
    setTimeout(callback, wait) {
      page.timer = { callback, wait };
      return page.timer;
    },
    clearTimeout(timer) { if (timer === page.timer) page.timer = undefined; },
    DOMParser: class {
      parseFromString(record) { return { querySelector: () => record }; }
    },
    async fetch(path, options) {
      page.request = [path, options.credentials, options.cache, options.mode, options.redirect];
      const status = typeof page.reply === "number" ? page.reply : page.reply ? 200 : 503;
      return { status, text: async () => page.reply };
    },
  });
  page.tick = reply => {
    page.reply = reply;
    const { callback } = page.timer;
    page.timer = undefined;
    return callback();
  };
  return page;
}

test("3D admission waits for the matching public release and opens the player once", async () => {
  const page = openGallery(true);
  const fragment = (count, day = "42", target = day) => {
    const next = minutes(Array(count).fill("Speech"), "6", day);
    next.replay = { getAttribute: () => "/parliament/" + target + "/gallery" };
    return next;
  };
  await page.tick(fragment(1));
  assert.match(page.house.waiting.note.textContent, /taken the floor/);
  await page.tick(fragment(4));
  assert.match(page.house.waiting.note.textContent, /last word/);
  await page.tick(fragment(2));
  assert.match(page.house.waiting.note.textContent, /last word/);
  assert.equal(page.timer.wait, 6000);
  assert.match(page.house.status.textContent, /in session/);
  assert.equal(page.house.list.children.length, 0);
  await page.tick(fragment(5, "43"));
  await page.tick(fragment(5, "42", "43"));
  assert.equal(page.reloads, 0);
  await page.tick(fragment(5));
  assert.equal(page.reloads, 1);
  page.events.online();
  assert.equal(page.timer, undefined);
});

test("3D admission stops waiting when the sitting is cancelled", async () => {
  const page = openGallery(true);
  await page.tick(null);
  assert.equal(page.timer.wait, 30000);
  await page.tick(minutes());
  assert.equal(page.house.status.textContent, "No sitting");
  assert.equal(page.house.waiting.hidden, true);
  assert.equal(page.timer, undefined);
  assert.equal(page.reloads, 0);
});

test("a withdrawn sitting stops admission checks, including after reconnecting", async () => {
  for (const status of [404, 410]) {
    const page = openGallery(true);
    await page.tick(status);
    page.events.online();
    assert.equal(page.timer, undefined);
    assert.equal(page.house.waiting.hidden, true);
    assert.match(page.house.status.textContent, /no longer available/);
  }
});

test("the gallery appends only new speeches from its sitting and stops after adjournment", async () => {
  const page = openGallery();
  const { house } = page;
  assert.equal(page.timer.wait, 15000);
  await page.tick(minutes(["Motion"], "6"));
  assert.deepEqual(page.request, ["/parliament/42/minutes", "omit", "no-store", "same-origin", "error"]);
  assert.equal(house.notice, null);
  assert.equal(house.status.text, "Live");
  assert.equal(page.timer.wait, 6000);
  await page.tick(minutes(["Another case"], undefined, "43"));
  await page.tick(minutes([], "15"));
  assert.deepEqual(house.list.children, ["Motion"]);
  await page.tick(minutes(["Motion", "Opposition", "Reply", "Rebuttal", "Speaker"]));
  assert.deepEqual(house.list.children, ["Motion", "Opposition", "Reply", "Rebuttal", "Speaker"]);
  assert.equal(house.status.text, "Adjourned");
  page.events.online();
  assert.equal(page.timer, undefined);
});

test("the waiting room recovers after disconnection and stops if the sitting expires", async () => {
  const page = openGallery();
  await page.tick(null);
  assert.equal(page.timer.wait, 30000);
  page.events.online();
  assert.equal(page.timer.wait, 1000);
  const pending = page.tick(minutes(["Motion"], "6"));
  page.document.hidden = true;
  page.events.visibilitychange();
  await pending;
  assert.equal(page.timer, undefined);
  assert.equal(page.house.notice.textContent, "Waiting");
  page.document.hidden = false;
  page.events.pageshow({ persisted: true });
  assert.equal(page.timer.wait, 1000);
  await page.tick(minutes());
  assert.equal(page.house.notice.textContent, "No sitting");
  assert.equal(page.timer, undefined);
});

test("the replay link arrives once with the fifth public speech and survives adjournment", async () => {
  const page = openGallery();
  const turns = ["Motion", "Opposition", "Reply", "Rebuttal", "Speaker"];
  const fragment = (count, delay, day) => {
    const next = minutes(turns.slice(0, count), delay, day);
    next.cost = "M$ 5,000";
    next.replay = {
      href: "/parliament/42/gallery",
      getAttribute(name) { return this[name]; },
    };
    return next;
  };
  await page.tick(fragment(4, "6"));
  assert.equal(page.house.replay, undefined);
  await page.tick(fragment(5, "6", "43"));
  assert.equal(page.house.replay, undefined);
  const mismatched = fragment(5, "6");
  mismatched.replay.href = "/parliament/43/gallery";
  await page.tick(mismatched);
  assert.equal(page.house.replay, undefined);
  await page.tick(fragment(5, "6"));
  assert.equal(page.house.replay.href, "/parliament/42/gallery");
  assert.equal(page.house.cost, undefined);
  const link = page.house.replay;
  await page.tick(fragment(5));
  assert.equal(page.house.replay, link);
  assert.equal(page.house.cost, "M$ 5,000");
  assert.equal(page.timer, undefined);
});

test("adjourned minutes replace the provisional cost once narration has been delivered", async () => {
  const page = openGallery();
  const lines = ["Motion", "Opposition", "Reply", "Rebuttal", "Speaker"];
  const waiting = minutes(lines, "15");
  waiting.status.text = "Adjourned";
  waiting.dataset.adjourned = "true";
  waiting.audio = { isAudio: true, remove() { page.house.audio = null; } };
  waiting.cost = { textContent: "M$ 5,000", replaceWith(next) { page.house.cost = next; } };
  await page.tick(waiting);
  assert.equal(page.house.status.text, "Adjourned");
  assert.equal(page.house.cost.textContent, "M$ 5,000");
  assert.ok(page.house.audio);
  const complete = minutes(lines);
  complete.cost = { textContent: "M$ 5,076" };
  await page.tick(complete);
  assert.equal(page.house.cost.textContent, "M$ 5,076");
  assert.equal(page.house.audio, null);
  assert.equal(page.house.list.children.length, 5);
  assert.equal(page.timer, undefined);
});

test("a repair notice replaces the pending message and stops the wait", async () => {
  const page = openGallery();
  const lines = ["Motion", "Opposition", "Reply", "Rebuttal", "Speaker"];
  const waiting = minutes(lines, "15");
  waiting.audio = { isAudio: true, textContent: "Awaiting recording" };
  await page.tick(waiting);
  const archive = minutes(lines);
  archive.audio = { isAudio: true, textContent: "Subtitles only" };
  await page.tick(archive);
  assert.equal(page.house.audio.textContent, "Subtitles only");
  assert.equal(page.timer, undefined);
});
