import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/parliament/minutes.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function minutes(lines = [], refresh, day = "42") {
  const record = {
    dataset: { house: day, refresh },
    notice: lines.length ? null : {
      textContent: refresh ? "Waiting" : "No sitting",
      remove() { record.notice = null; },
    },
    list: { children: lines, append(...items) { lines.push(...items); } },
    status: {
      text: refresh ? (lines.length ? "Live" : "Waiting") : (lines.length ? "Adjourned" : "No sitting"),
      replaceWith(next) { record.status.text = next.text; },
    },
    querySelector(selector) {
      return { ol: record.list, ".house-notice": record.notice, ".house-bar strong": record.status }[selector];
    },
    querySelectorAll() { return lines; },
  };
  return record;
}

function openGallery() {
  const house = minutes([], "15");
  const events = {};
  const addEventListener = (name, callback) => { events[name] = callback; };
  const document = { hidden: false, querySelector: () => house, addEventListener };
  const page = { house, document, events };
  script.runInNewContext({
    document, window: { addEventListener }, AbortController,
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
      return { status: page.reply ? 200 : 503, text: async () => page.reply };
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
