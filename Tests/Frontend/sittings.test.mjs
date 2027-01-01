import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const script = new Script(readFileSync(new URL("../../Public/assets/sittings/live.js", import.meta.url), "utf8"));

function openPage(pathname = "/consultations", search = "") {
  let now = 0;
  const timers = new Map();
  const listeners = {};
  const requests = [];
  const label = {};
  const offline = { hidden: true };
  const strip = {
    classList: {
      toggle(name, active) { strip[name] = active; },
      remove(name) { strip[name] = false; },
    },
  };
  const clock = { closest: selector => selector === ".sitting-strip" ? strip : null };
  const page = { record: "old", currentTime: 500, next: 900, links: ["/decrees/12"], pending: 0 };
  const current = {
    contains: item => item === current || (item && item === page.focusedLink),
    querySelector: () => null,
    querySelectorAll: () => [],
    isEqualNode: () => false,
    replaceWith: next => { page.record = next.record; },
    id: "MUA-DEC-12",
    dataset: { now: 500, next: 900, refreshAt: 505, headline: "Ordinary proceedings" },
    innerHTML: "before",
  };
  const document = {
    hidden: false,
    getElementById: id => pathname === "/" ? { "ministry-activity": current, "activity-offline": offline }[id] : null,
    addEventListener: (event, fn) => { listeners[event] = fn; },
    querySelector: selector => ({
      "[data-activity]": label, "[data-countdown]": clock, "article.decree": current, "#decree-results": current,
    })[selector],
  };
  class DOMParser {
    parseFromString() {
      return {
        getElementById: id => ({
          ...current, id, innerHTML: "after", record: "new",
          querySelector: selector => selector === ".sitting-next" ? page.ballot : null,
          dataset: { now: page.currentTime, next: page.next, headline: "Administrative appeal" },
          querySelectorAll: () => page.links.map((href, index) => ({
            getAttribute: () => href, closest: () => index < page.pending ? null : {},
          })),
        }),
        querySelector: () => ({ id: current.id, record: "new" }),
      };
    }
  }
  script.runInNewContext({
    document, location: { pathname, search }, window: { addEventListener() {} },
    performance: { now: () => now }, AbortSignal, DOMParser, URLSearchParams,
    setTimeout(fn, ms) { timers.set(fn, ms); return fn; },
    clearTimeout(fn) { timers.delete(fn); },
    async fetch(path, options) {
      requests.push(path);
      assert.equal(options.credentials, "omit");
      assert.equal(options.mode, "same-origin");
      return { ok: !page.offline && path !== page.unavailable, text: async () => "" };
    },
  });
  function run(name) {
    const fn = [...timers.keys()].find(item => item.name === name);
    assert.ok(fn);
    timers.delete(fn);
    return fn();
  }
  return { document, label, clock, strip, offline, page, requests, current, timers, listeners, run, advance(ms) { now += ms; } };
}

test("the sitting clock uses the server time and never reloads a voting form", async () => {
  const view = openPage();
  await view.run("refresh");
  assert.equal(view.clock.textContent, "06:40");
  view.advance(1000);
  view.run("tick");
  assert.equal(view.clock.textContent, "06:39");
  assert.deepEqual(view.requests, ["/sittings/live"]);
  view.document.hidden = true;
  view.listeners.visibilitychange();
  assert.equal(view.timers.size, 0);
  view.document.hidden = false;
  view.listeners.visibilitychange();
  view.page.currentTime = 901;
  view.page.next = 1800;
  await view.run("refresh");
  assert.equal(view.clock.textContent, "14:59");
});

test("a new order refreshes the decree after keyboard focus leaves it", async () => {
  const view = openPage("/decrees/12");
  view.document.activeElement = view.current;
  await view.run("refresh");
  assert.equal(view.page.record, "old");
  view.document.activeElement = null;
  await view.run("refresh");
  assert.equal(view.page.record, "new");
  await view.run("refresh");
  assert.deepEqual(view.requests, ["/sittings/live", "/sittings/live", "/decrees/12", "/sittings/live"]);
});

test("a new filing refreshes the register before an order is issued", async () => {
  const view = openPage("/decrees");
  await view.run("refresh");
  view.page.links.unshift("/decrees/12#appeal");
  view.page.pending = 1;
  await view.run("refresh");
  await view.run("refresh");
  // The URL and its position can stay the same when the appeal becomes an order.
  view.page.pending = 0;
  await view.run("refresh");
  assert.equal(view.requests.filter(path => path === "/decrees").length, 3);
});

test("submitting an empty search restores live register updates", async () => {
  for (const search of ["?q=", "?q=++%20"]) {
    const view = openPage("/decrees", search);
    await view.run("refresh");
    assert.deepEqual(view.requests, ["/sittings/live", "/decrees"]);
    assert.equal(view.page.record, "new");
  }
});

test("sitting updates never repeat a search or replace a pinned page", async () => {
  for (const search of ["?q=lift", "?q=&q=lift", "?page=2&through=12", "?through=12&q="]) {
    const view = openPage("/decrees", search);
    await view.run("refresh");
    view.page.links.unshift("/decrees/13");
    await view.run("refresh");
    assert.deepEqual(view.requests, ["/sittings/live", "/sittings/live"]);
    assert.equal(view.page.record, "old");
  }
});

test("a failed decree refresh leaves the sitting clock running and retries the record", async () => {
  const view = openPage("/decrees/12");
  view.page.unavailable = "/decrees/12";
  await view.run("refresh");
  assert.equal(view.page.record, "old");
  assert.equal(view.label.textContent, "Administrative appeal");
  assert.ok([...view.timers.values()].includes(30000));
  view.page.unavailable = null;
  await view.run("refresh");
  assert.equal(view.page.record, "new");
});

test("an unavailable board does not announce a new sitting", async () => {
  const view = openPage();
  view.page.offline = true;
  await view.run("refresh");
  assert.equal(view.clock.textContent, "—");
  assert.match(view.label.textContent, /Awaiting/);
  view.page.offline = false;
  await view.run("refresh");
  assert.equal(view.label.textContent, "Administrative appeal");
});

test("the whole sitting strip warns from 03:00 until the next boundary", async () => {
  const view = openPage();
  view.page.currentTime = 719;
  await view.run("refresh");
  assert.equal(view.clock.textContent, "03:01");
  assert.equal(view.strip["closing-soon"], false);
  view.advance(1000);
  view.run("tick");
  assert.equal(view.clock.textContent, "03:00");
  assert.equal(view.strip["closing-soon"], true);
  view.advance(179000);
  view.run("tick");
  assert.equal(view.strip["closing-soon"], true);
  view.advance(1000);
  view.run("tick");
  assert.equal(view.strip["closing-soon"], false);
  view.page.currentTime = 901;
  view.page.next = 1800;
  await view.run("refresh");
  assert.equal(view.strip["closing-soon"], false);
});

test("a visitor arriving in the final minutes sees the warning immediately", async () => {
  const view = openPage();
  view.page.currentTime = 810;
  await view.run("refresh");
  assert.equal(view.strip["closing-soon"], true);
  view.page.offline = true;
  view.advance(91000);
  await view.run("refresh");
  assert.equal(view.strip["closing-soon"], false);
});

test("home uses its embedded clock then checks admission without fetching the entire site", async () => {
  const view = openPage("/");
  assert.equal(view.clock.textContent, "06:40");
  assert.equal(view.label.textContent, "Ordinary proceedings");
  assert.deepEqual(view.requests, []);
  assert.ok([...view.timers.values()].includes(6000));
  view.page.currentTime = 506;
  await view.run("refresh");
  assert.equal(view.clock.textContent, "06:34");
  assert.equal(view.page.record, "new");
  assert.deepEqual(view.requests, ["/ministry/activity"]);
  assert.ok([...view.timers.values()].includes(30000));
});

test("home retains the last edition during an outage and resumes after recovery", async () => {
  const view = openPage("/");
  view.page.offline = true;
  await view.run("refresh");
  assert.equal(view.offline.hidden, false);
  assert.equal(view.page.record, "old");
  view.page.offline = false;
  await view.run("refresh");
  assert.equal(view.page.record, "new");
  assert.equal(view.offline.hidden, true);
  view.document.hidden = true;
  view.listeners.visibilitychange();
  assert.equal(view.timers.size, 0);
});

test("home updates while a ballot link has focus without switching to another ballot", async () => {
  for (const same of [true, false]) {
    const view = openPage("/");
    const href = "/consultations/1234";
    view.document.activeElement = view.page.focusedLink = {
      getAttribute: () => href,
      closest: selector => selector === ".sitting-next",
    };
    let focused;
    view.page.ballot = {
      querySelectorAll: () => [{
        getAttribute: () => same ? href : "/consultations/1235",
        focus: () => { focused = "vote"; },
      }],
      querySelector: selector => selector === "h2" ? { focus: () => { focused = "heading"; } } : null,
    };
    await view.run("refresh");
    assert.equal(view.page.record, "new");
    assert.equal(focused, same ? "vote" : "heading");
  }
});
