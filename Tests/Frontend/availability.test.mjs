import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/consultations/availability.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function openPage({ waiting = true, hidden = false, lastClosedDay } = {}) {
  const message = {
    hidden: true, dataset: { lastClosedDay },
    textContent: "The next ballot will appear here automatically.",
  };
  const events = {};
  const page = { message, requests: 0, reloads: 0 };
  const document = {
    hidden,
    querySelector: selector => waiting && selector === "[data-awaiting-ballot] [data-availability-message]" ? message : null,
    addEventListener(name, callback) { events[name] = callback; },
  };
  const window = {
    addEventListener(name, callback) { events[name] = callback; },
    location: { reload() { page.reloads++; } },
    setTimeout(callback, wait) {
      assert.equal(page.timer, undefined);
      page.timer = { callback, wait };
      return page.timer;
    },
    clearTimeout(timer) { if (timer === page.timer) page.timer = undefined; },
  };
  script.runInNewContext({
    document, window, AbortSignal,
    async fetch(path, options) {
      page.requests++;
      page.request = [path, options.credentials, options.cache, options.mode, options.redirect];
      return page.reply;
    },
  });
  page.hide = value => { document.hidden = value; events.visibilitychange?.(); };
  page.online = () => events.online?.();
  page.restore = () => events.pageshow?.({ persisted: true });
  page.tick = reply => {
    page.reply = reply;
    const { callback } = page.timer;
    page.timer = undefined;
    return callback();
  };
  return page;
}

const closed = { status: 204, ok: true };
const open = { status: 200, ok: true, json: async () => ({ day: 42 }) };

test("the register checks without credentials and reloads only on confirmation", async () => {
  const page = openPage();
  assert.equal(page.message.hidden, false);
  assert.equal(page.timer.wait, 30_000);
  await page.tick(closed);
  assert.deepEqual(page.request, ["/consultations/availability", "omit", "no-store", "same-origin", "error"]);
  assert.equal(page.reloads, 0);
  assert.equal(page.timer.wait, 30_000);
  await page.tick(open);
  assert.equal(page.reloads, 1);
  assert.equal(page.timer, undefined);
});

test("only a newer open ballot can replace a closed report", async () => {
  const page = openPage({ lastClosedDay: "41" });
  for (const day of [40, 41]) {
    await page.tick({ ...open, json: async () => ({ day }) });
  }
  await page.tick({ ...open, status: 202 });
  assert.equal(page.reloads, 0);
  await page.tick(open);
  assert.equal(page.reloads, 1);
});

test("a ballot or a pinned report never starts the watcher", () => {
  const page = openPage({ waiting: false });
  page.restore();
  page.online();
  assert.equal(page.timer, undefined);
  assert.equal(page.requests, 0);
});

test("a background response cannot navigate or duplicate a request", async () => {
  const page = openPage({ hidden: true });
  assert.equal(page.timer, undefined);
  page.hide(false);
  assert.equal(page.timer.wait, 0);
  const pending = page.tick(open);
  page.online();
  assert.equal(page.timer, undefined);
  page.hide(true);
  await pending;
  assert.equal(page.reloads, 0);
  assert.equal(page.timer, undefined);
  page.hide(false);
  await page.tick(open);
  assert.equal(page.reloads, 1);
});

test("errors and unexpected responses back off and recover without losing the report", async () => {
  const page = openPage();
  const normal = page.message.textContent;
  await page.tick({ ok: false, status: 503 });
  assert.notEqual(page.message.textContent, normal);
  assert.equal(page.timer.wait, 60_000);
  await page.tick({ ...open, json: async () => ({ day: "unexpected" }) });
  assert.equal(page.timer.wait, 120_000);
  assert.equal(page.reloads, 0);
  page.restore();
  assert.equal(page.timer.wait, 0);
  await page.tick(closed);
  assert.equal(page.timer.wait, 30_000);
  assert.equal(page.message.textContent, normal);
  page.online();
  assert.equal(page.timer.wait, 0);
  await page.tick(open);
  assert.equal(page.reloads, 1);
});
