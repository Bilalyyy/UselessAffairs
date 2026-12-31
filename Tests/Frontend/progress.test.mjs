import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/consultations/progress.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function fixture(...replies) {
  return openCard({}, ...replies);
}

function openCard(initial, ...replies) {
  const calls = [];
  const timers = new Map();
  let now = 0;
  let visibility;
  const listeners = new Map();
  const motion = {
    matches: !!initial.reduce,
    addEventListener(_, fn) { this.change = fn; },
    removeEventListener() { this.change = undefined; },
  };
  function fragment(input) {
    const options = typeof input === "object" ? input : {
      day: input === "suspended" ? "42" : input, suspended: input === "suspended", published: input === "42",
    };
    const { day = "42", published, suspended, sealed, elapsed, at, serverTime = 100 } = options;
    const current = published ? "Decree" : options.current ?? "Inquiry";
    const labels = ["Selection", "Referral", "Inquiry", "Decree"];
    const message = { textContent: published ? "Decree published" : "Official notice" };
    const steps = labels.map((textContent, index) => ({
      textContent,
      dataset: options.legacy || index >= labels.indexOf(current) ? {} : { record: textContent + " recorded" },
      "aria-current": textContent === current ? "step" : undefined,
      setAttribute(name, value) { this[name] = value; },
      removeAttribute(name) { delete this[name]; },
    }));
    const label = elapsed ? "Administrative delay" : sealed ? "Scheduled publication in" : "Next review in";
    const clock = at === undefined ? null : {
      dataset: { at, label }, hidden: true,
      hasAttribute: name => name === "data-elapsed" && elapsed,
    };
    const { opensAt, gallery } = options;
    const galleryClock = opensAt === undefined ? null : {
      dataset: { at: opensAt, label: "Public gallery opens in" },
      hasAttribute: () => false,
    };
    const notes = Array.from({ length: options.notes ?? 0 }, () => ({
      setAttribute(name, value) { this[name] = value; },
    }));
    return {
      dataset: { caseDay: day, caseNow: serverTime },
      innerHTML: JSON.stringify({ day, published, suspended, sealed, elapsed, at, current, opensAt, gallery }),
      galleryClock, gallery,
      published: !!published, suspended: !!suspended, notes, clock, steps, message,
      hasAttribute(name) {
        if (name === "data-suspended") return suspended;
        if (name === "data-sealed") return sealed;
        return name === "data-pending" && !published && !suspended;
      },
      setAttribute(name, value) { this[name] = value; },
      toggleAttribute(name, value) { this[name] = value; },
      querySelectorAll(selector) {
        if (selector === ".case-track li") return steps;
        assert.equal(selector, ".case-minute span");
        return notes;
      },
      querySelector(selector) {
        if (selector === ".case-status a") return published;
        if (selector === ".case-clock") return clock;
        if (selector === '.case-gallery [role="timer"]') return galleryClock;
        if (selector === '.case-status [role="status"]') return message;
        if (selector === '.case-track li[aria-current="step"]') return steps.find(step => step["aria-current"]);
      },
      replaceWith(other) { card = other; },
    };
  }
  let card = fragment(initial);
  const document = {
    hidden: false,
    querySelector(selector) {
      assert.equal(selector, ".case-progress[data-case-day]");
      return card;
    },
    addEventListener(_, fn) { visibility = fn; },
    removeEventListener(_, fn) { if (visibility === fn) visibility = undefined; },
  };
  script.runInNewContext({
    document, AbortSignal, performance: { now: () => now },
    window: {
      matchMedia: () => motion,
      addEventListener(name, fn) { listeners.set(name, fn); },
      removeEventListener(name) { listeners.delete(name); },
      clearTimeout(fn) { timers.delete(fn); },
      setTimeout(fn, wait) { timers.set(fn, wait); return fn; },
    },
    DOMParser: class {
      parseFromString(body) { return { querySelector: () => fragment(body) }; }
    },
    async fetch(url, options) {
      calls.push([url, options.credentials, options.cache]);
      const reply = replies.shift();
      return { ok: !!reply, text: async () => reply };
    },
  });
  const task = name => [...timers.keys()].find(fn => fn.name === name);
  return {
    calls, timers,
    get card() { return card; },
    get wait() { return timers.get(task("refresh")); },
    get current() { return card.steps.filter(s => s["aria-current"]).map(s => s.textContent); },
    get stepWait() { return timers.get(task("advance")); },
    get published() { return card.published; },
    get suspended() { return card.suspended; },
    async tick(name = "refresh") {
      const fn = task(name);
      assert.ok(fn, "Expected a scheduled " + name);
      timers.delete(fn);
      await fn();
    },
    advance(ms) { now += ms; },
    restore() { listeners.get("pageshow")?.({ persisted: true }); },
    reconnect() { listeners.get("online")?.(); },
    hide(hidden) { document.hidden = hidden; visibility?.(); },
    reduceMotion() { motion.matches = true; motion.change?.(); },
  };
}

test("a visible card updates the selected case without reloading the ballot, then stops", async () => {
  const page = fixture("42");
  assert.equal(page.wait, 60_000);
  page.hide(true);
  assert.equal(page.wait, undefined);
  page.hide(false);
  assert.equal(page.wait, 0);
  await page.tick();
  assert.deepEqual(page.calls, [["/consultations/42/progress", "omit", "no-store"]]);
  assert.equal(page.published, true);
  page.hide(true);
  page.hide(false);
  assert.equal(page.wait, undefined);
});

test("doors require server confirmation, then the card follows the usual minute checks", async () => {
  const page = openCard({ opensAt: 385, reduce: true }, { opensAt: 385, serverTime: 380 },
    { gallery: "open", serverTime: 385 }, { gallery: "live", serverTime: 445 },
    { gallery: "replay", serverTime: 505 }, "42");
  assert.equal(page.wait, 60_000);
  assert.equal(page.card.galleryClock.textContent, "Public gallery opens in 04:45");
  page.advance(1000);
  await page.tick("updateClock");
  assert.equal(page.card.galleryClock.textContent, "Public gallery opens in 04:44");
  assert.equal(page.calls.length, 0);
  page.hide(true);
  assert.equal(page.timers.size, 0);
  page.advance(279_000);
  page.hide(false);
  await page.tick();
  assert.equal(page.card.galleryClock.textContent, "Public gallery opens in 00:05");
  assert.equal(page.wait, 5000);
  page.advance(5000);
  await page.tick("updateClock");
  assert.equal(page.card.galleryClock.textContent, "Checking gallery access…");
  assert.equal(page.card.gallery, undefined);
  for (const state of ["open", "live", "replay"]) {
    await page.tick();
    assert.equal(page.card.gallery, state);
    assert.equal(page.card.galleryClock, null);
    assert.equal(page.wait, 60_000);
    page.advance(60_000);
  }
  await page.tick();
  assert.equal(page.published, true);
  assert.equal(page.timers.size, 0);
});

test("the gallery and case clocks share one tick and keep separate deadlines", async () => {
  const page = openCard({ at: 140, opensAt: 110 }, { at: 140, gallery: "open", serverTime: 110 });
  assert.equal(page.wait, 10_000);
  assert.equal(page.timers.size, 2);
  page.advance(9000);
  await page.tick("updateClock");
  assert.equal(page.card.galleryClock.textContent, "Public gallery opens in 00:01");
  assert.equal(page.card.clock.textContent, "Next review in 00:31");
  page.advance(1000);
  await page.tick();
  assert.equal(page.card.clock.textContent, "Next review in 00:30");
  assert.equal(page.wait, 31_000);
});

test("a failed opening check never enables a link locally or loops on the deadline", async () => {
  const page = openCard({ opensAt: 105 }, null, "suspended");
  page.advance(5000);
  await page.tick("updateClock");
  await page.tick();
  assert.equal(page.card.gallery, undefined);
  assert.equal(page.card.galleryClock.textContent, "Gallery access unconfirmed. Retrying shortly.");
  assert.equal(page.wait, 120_000);
  page.reconnect();
  await page.tick();
  assert.equal(page.suspended, true);
  assert.equal(page.timers.size, 0);
});

test("failures and other cases leave the card intact and back off until recovery", async () => {
  const page = fixture(null, "43", null, "42");
  for (const wait of [120_000, 240_000, 300_000]) {
    await page.tick();
    assert.equal(page.published, false);
    assert.equal(page.wait, wait);
  }
  await page.tick();
  assert.equal(page.published, true);
  assert.equal(page.wait, undefined);
});

test("administrative suspension stops polling without announcing a decree", async () => {
  const page = fixture("suspended");
  await page.tick();
  assert.equal(page.suspended, true);
  assert.equal(page.published, false);
  page.hide(true);
  page.hide(false);
  assert.equal(page.wait, undefined);
});

test("a sealed decree checks at the deadline and retries until the register confirms publication", async () => {
  const page = openCard({ at: 103, sealed: true, notes: 3 },
    { at: 103, serverTime: 104, elapsed: true, sealed: true, notes: 2 }, "42");
  assert.equal(page.card.clock.textContent, "Scheduled publication in 00:03");
  assert.equal(page.wait, 4000);
  page.advance(3000);
  await page.tick("updateClock");
  assert.equal(page.card.clock.hidden, false);
  assert.equal(page.card.clock.textContent, "Awaiting confirmation");
  assert.equal(page.published, false);
  await page.tick();
  assert.equal(page.card.clock.textContent, "Administrative delay 00:01");
  assert.equal(page.wait, 5000);
  page.advance(5000);
  await page.tick("updateClock");
  assert.equal(page.card.clock.textContent, "Administrative delay 00:06");
  await page.tick();
  assert.equal(page.published, true);
  assert.deepEqual(page.current, ["Inquiry"]);
  assert.equal(page.stepWait, 1000);
  page.advance(1000);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Decree"]);
  assert.equal(page.timers.size, 0);
  page.restore();
  assert.equal(page.wait, undefined);
});

test("an open page visits confirmed milestones in order while the decree link is already available", async () => {
  const page = openCard({ current: "Selection" }, "42");
  page.advance(60_000);
  await page.tick();
  assert.equal(page.published, true);
  assert.equal(page.wait, undefined);
  assert.deepEqual(page.current, ["Referral"]);
  assert.equal(page.card.message.textContent, "Referral recorded");
  assert.equal(page.stepWait, 9_000);
  page.advance(9_000);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Inquiry"]);
  assert.equal(page.card.message.textContent, "Inquiry recorded");
  assert.equal(page.stepWait, 9_000);
  page.advance(9_000);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Decree"]);
  assert.equal(page.card.message.textContent, "Decree published");
  assert.equal(page.card["data-replaying"], false);
  assert.equal(page.calls.length, 1);
  assert.equal(page.timers.size, 0);
});

test("another snapshot continues the visible step for its remaining time", async () => {
  const page = openCard({ current: "Selection" }, { current: "Inquiry" }, "42");
  page.advance(500);
  page.reconnect();
  await page.tick();
  assert.deepEqual(page.current, ["Selection"]);
  assert.equal(page.stepWait, 8_500);
  page.advance(8_500);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Referral"]);
  page.advance(800);
  page.reconnect();
  await page.tick();
  assert.deepEqual(page.current, ["Referral"]);
  assert.equal(page.stepWait, 8_200);
  page.advance(8_200);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Inquiry"]);
  page.advance(9_000);
  await page.tick("advance");
  assert.deepEqual(page.current, ["Decree"]);
  assert.equal(page.timers.size, 0);
});

test("hiding the page or reducing motion finishes a published replay without restarting polling", async () => {
  for (const interrupt of [page => page.hide(true), page => page.reduceMotion()]) {
    const page = openCard({ current: "Selection" }, "42");
    page.advance(60_000);
    await page.tick();
    assert.deepEqual(page.current, ["Referral"]);
    page.reconnect();
    assert.equal(page.wait, undefined);
    interrupt(page);
    assert.deepEqual(page.current, ["Decree"]);
    assert.equal(page.card.message.textContent, "Decree published");
    assert.equal(page.card["data-replaying"], false);
    page.hide(false);
    page.restore();
    assert.equal(page.timers.size, 0);
    assert.equal(page.calls.length, 1);
  }
});

test("direct entry, reduced motion and missing records never replay a case", async () => {
  const published = openCard({ published: true });
  assert.deepEqual(published.current, ["Decree"]);
  assert.equal(published.timers.size, 0);
  for (const legacy of [true, false]) {
    const page = openCard({ current: "Selection", reduce: !legacy }, { published: true, legacy });
    await page.tick();
    assert.deepEqual(page.current, ["Decree"]);
    assert.equal(page.timers.size, 0);
  }
});

test("suspension takes immediate precedence over the visible sequence", async () => {
  const page = openCard({ current: "Selection" }, { current: "Inquiry" }, "suspended");
  page.advance(60_000);
  await page.tick();
  assert.deepEqual(page.current, ["Referral"]);
  await page.tick();
  assert.deepEqual(page.current, ["Inquiry"]);
  assert.equal(page.suspended, true);
  assert.equal(page.timers.size, 0);
});

test("unchanged fragments keep rotating the same notes without fetching on each tick", async () => {
  const state = { at: 4000, notes: 3 };
  const page = openCard(state, { ...state, serverTime: 160 });
  const card = page.card;
  const visible = () => card.notes.findIndex(n => n["aria-hidden"] === "false");
  assert.equal(visible(), 0);
  assert.ok([...page.timers.values()].includes(25000));
  await page.tick("nextNote");
  assert.equal(visible(), 1);
  assert.equal(page.calls.length, 0);
  assert.equal(card.clock.textContent, "Next review in 01:05:00");
  await page.tick();
  assert.equal(page.card, card);
  assert.equal(visible(), 1);
  assert.equal(card.clock.textContent, "Next review in 01:04:00");
  page.hide(true);
  assert.equal(page.timers.size, 0);
  page.hide(false);
  assert.equal(page.wait, 0);
});

test("reduced motion suppresses rotation, without disabling the live register or the clock", async () => {
  const page = openCard({ at: 140, notes: 3, reduce: true }, "42");
  assert.equal(page.timers.size, 2);
  assert.equal(page.card.clock.textContent, "Next review in 00:40");
  page.restore();
  assert.equal(page.wait, 0);
  await page.tick();
  assert.equal(page.published, true);
  assert.equal(page.timers.size, 0);
});

test("a late sealed decree returns to regular polling after a minute", () => {
  const page = openCard({ at: 40, sealed: true, elapsed: true });
  assert.equal(page.wait, 60_000);
  assert.equal(page.card.clock.textContent, "Administrative delay 01:00");
});

test("a network failure near publication does not postpone the deadline check by two minutes", async () => {
  const page = openCard({ at: 167, sealed: true }, null, null, "42");
  page.advance(60_000);
  await page.tick();
  assert.equal(page.wait, 8000);
  page.advance(8000);
  await page.tick();
  assert.equal(page.published, false);
  assert.equal(page.wait, 15_000);
  await page.tick();
  assert.equal(page.published, true);
  assert.equal(page.timers.size, 0);
});

test("a reconnect bypasses network backoff only while a pending card is visible", async () => {
  const page = openCard({ at: 110 }, null, "42");
  page.advance(11_000);
  await page.tick("updateClock");
  await page.tick();
  assert.equal(page.card.clock.textContent, "Awaiting confirmation");
  assert.equal(page.wait, 120_000);
  page.reconnect();
  assert.equal(page.wait, 0);
  page.hide(true);
  page.reconnect();
  assert.equal(page.wait, undefined);
  page.hide(false);
  await page.tick();
  assert.equal(page.published, true);
  page.reconnect();
  assert.equal(page.timers.size, 0);
});
