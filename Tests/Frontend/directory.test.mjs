import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/ministry/directory.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function directory() {
  const document = Object.assign(new EventTarget(), {
    querySelector: () => null,
    querySelectorAll: () => [office],
    closest: () => document.activeElement?.closest() ?? null,
  });
  const link = { closest: () => office };
  const summary = Object.assign(new EventTarget(), {
    focus() { document.activeElement = summary; },
  });
  const office = Object.assign(new EventTarget(), {
    open: false,
    querySelector: () => summary,
    contains: element => element === link || element === summary,
  });
  script.runInNewContext({ document });
  return {
    office, summary, link, document,
    enter(pointerType) { office.dispatchEvent(Object.assign(new Event("pointerenter"), { pointerType })); },
    leave() { office.dispatchEvent(new Event("pointerleave")); },
    escape() { document.dispatchEvent(Object.assign(new Event("keydown"), { key: "Escape" })); },
  };
}

test("a pointer preview does not hide a focused reference and Escape restores focus", () => {
  const page = directory();
  page.enter("mouse");
  assert.equal(page.office.open, true);
  page.document.activeElement = page.link;
  page.leave();
  assert.equal(page.office.open, true);
  page.escape();
  assert.equal(page.office.open, false);
  assert.equal(page.document.activeElement, page.summary);
});

test("only a mouse previews a reference and a click pins it open", () => {
  const page = directory();
  page.enter("touch");
  assert.equal(page.office.open, false);
  page.enter("mouse");
  page.leave();
  assert.equal(page.office.open, false);
  page.enter("mouse");
  const click = Object.assign(new Event("click", { cancelable: true }), { detail: 1 });
  page.summary.dispatchEvent(click);
  assert.equal(click.defaultPrevented, true);
  page.leave();
  assert.equal(page.office.open, true);
});
