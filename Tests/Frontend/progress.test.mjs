import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/consultations/progress.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function fixture(...replies) {
  const calls = [];
  let timer, visibility;
  function fragment(day, published = false, suspended = false) {
    return {
      dataset: { caseDay: day },
      published, suspended,
      hasAttribute(name) {
        if (name === "data-suspended") return suspended;
        return name === "data-pending" && !published && !suspended;
      },
      querySelector(selector) {
        if (selector === ".case-status a") return published;
        return selector === '[aria-current="step"]';
      },
      isEqualNode(other) { return published === other.published && suspended === other.suspended; },
      replaceWith(other) { card = other; },
    };
  }
  let card = fragment("42");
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
    document, AbortSignal,
    window: {
      clearTimeout() { timer = undefined; },
      setTimeout(fn, wait) { timer = { fn, wait }; return 1; },
    },
    DOMParser: class {
      parseFromString(body) { return { querySelector: () => body === "suspended" ? fragment("42", false, true) : fragment(body, body === "42") }; }
    },
    async fetch(url, options) {
      calls.push([url, options.credentials, options.cache]);
      const reply = replies.shift();
      return { ok: !!reply, text: async () => reply };
    },
  });
  return {
    calls,
    get wait() { return timer?.wait; },
    get published() { return card.published; },
    get suspended() { return card.suspended; },
    async tick() { const fn = timer.fn; timer = undefined; await fn(); },
    hide(hidden) { document.hidden = hidden; visibility?.(); },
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
