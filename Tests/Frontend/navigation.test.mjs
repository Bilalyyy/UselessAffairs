import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/shared/navigation.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function navigation() {
  const handlers = {};
  let resize;
  const menu = {};
  const toggle = Object.assign(new EventTarget(), {
    hidden: true,
    getAttribute(name) { return this[name]; },
    setAttribute(name, value) { this[name] = value; },
    focus() { document.activeElement = this; },
  });
  const header = { offsetHeight: 71, contains: target => target === toggle || target === menu };
  const style = { setProperty(name, value) { this[name] = value; } };
  const document = {
    documentElement: { style },
    querySelector: selector => selector === ".masthead" ? header : toggle,
    getElementById: () => menu,
    addEventListener(type, handler) { handlers[type] = handler; },
  };
  class ResizeObserver {
    constructor(callback) { resize = callback; }
    observe(element) { assert.equal(element, header); }
  }
  const window = { ResizeObserver, matchMedia: () => new EventTarget() };
  script.runInNewContext({ document, window, ResizeObserver });
  return { document, header, toggle, menu, handlers, style, resize };
}

test("anchor clearance follows the actual header height as the menu wraps", () => {
  const { header, style, resize } = navigation();
  resize();
  assert.equal(style["--masthead-height"], "71px");
  header.offsetHeight = 259;
  resize();
  assert.equal(style["--masthead-height"], "259px");
});

test("leaving the menu collapses it without taking focus from the page", () => {
  for (const action of ["focusin", "click"]) {
    const { toggle, menu, handlers, document } = navigation();
    toggle.dispatchEvent(new Event("click"));
    handlers[action]({ target: menu });
    assert.equal(toggle["aria-expanded"], "true");
    const outside = {};
    document.activeElement = outside;
    handlers[action]({ target: outside });
    assert.equal(toggle["aria-expanded"], "false");
    assert.equal(document.activeElement, outside);
  }
});

test("Escape dismisses only the open menu and returns focus to its button", () => {
  const { toggle, handlers, document } = navigation();
  toggle.dispatchEvent(new Event("click"));
  const escape = Object.assign(new Event("keydown", { cancelable: true }), { key: "Escape" });
  handlers.keydown(escape);
  assert.equal(escape.defaultPrevented, true);
  assert.equal(toggle["aria-expanded"], "false");
  assert.equal(document.activeElement, toggle);
});
