import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/shared/cookie-notice.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

// Each page runs the shipped script in a fresh context. Only the tab's storage survives.
function loadPage(storage) {
  const window = new EventTarget();
  const close = new EventTarget();
  const refuse = Object.assign(new EventTarget(), { dataset: { receipt: "Refused" } });
  const text = { focus() {} };
  const elements = {
    "#dismiss-notice": close,
    "#notice-title": {},
    "#notice-text": text,
    ".notice-content": {},
    ".refusal-actions": { querySelectorAll: () => [refuse] },
  };
  const notice = Object.assign(new EventTarget(), {
    hidden: true, offsetHeight: 120, querySelector: selector => elements[selector],
  });
  const style = {
    setProperty(name, value) { this[name] = value; },
    removeProperty(name) { delete this[name]; },
  };
  script.runInNewContext({
    window,
    get sessionStorage() { return storage(); },
    document: {
      getElementById: id => id === "cookie-notice" ? notice : null,
      documentElement: { style },
    },
    ResizeObserver: class { observe() {} disconnect() {} },
  });
  return { window, notice, close, refuse, text, style };
}

function newTab() {
  const values = new Map();
  return () => ({ getItem: key => values.get(key), setItem: (key, value) => values.set(key, value) });
}

test("closing hides the notice on reload and history restoration in the same tab", () => {
  const tab = newTab();
  const earlier = loadPage(tab);
  const current = loadPage(tab);
  assert.equal(earlier.notice.hidden, false);
  assert.equal(earlier.style["--notice-height"], "120px");
  current.close.dispatchEvent(new Event("click"));
  assert.equal(current.notice.hidden, true);
  assert.equal(loadPage(tab).notice.hidden, true);
  earlier.window.dispatchEvent(Object.assign(new Event("pageshow"), { persisted: true }));
  assert.equal(earlier.notice.hidden, true);
  assert.equal(earlier.style["--notice-height"], undefined);
  assert.equal(loadPage(newTab()).notice.hidden, false);
});

test("the receipt remains readable until navigation", () => {
  const tab = newTab();
  const page = loadPage(tab);
  page.refuse.dispatchEvent(new Event("click"));
  assert.equal(page.text.textContent, "Refused");
  assert.equal(page.notice.hidden, false);
  assert.equal(loadPage(tab).notice.hidden, true);
});

test("Escape still closes the notice when storage is blocked or full", () => {
  const unavailable = () => { throw new Error("Storage unavailable"); };
  for (const storage of [unavailable, () => ({ getItem: () => null, setItem: unavailable })]) {
    const page = loadPage(storage);
    assert.equal(page.notice.hidden, false);
    page.notice.dispatchEvent(Object.assign(new Event("keydown"), { key: "Escape" }));
    assert.equal(page.notice.hidden, true);
    assert.equal(page.style["--notice-height"], undefined);
  }
});
