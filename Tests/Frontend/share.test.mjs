import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/decrees/share.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });
const url = "https://ministry.example.org/decrees/42";
const title = "A & B? · MUA-DEC-42";
const question = "A & B? #42 Bcc: example";

function loadPage(navigator) {
  function listen(type, handler) { this[type] = handler; }
  function focus() { this.focused = true; }
  const bookmark = { href: url };
  const status = { textContent: "Copy link" };
  const copy = { addEventListener: listen, querySelector: () => status };
  const share = { addEventListener: listen, focus, setAttribute(key, value) { this[key] = value; } };
  const field = { focus, select() { this.selected = true; } };
  const links = [];
  const group = { append: a => links.push(a), get childElementCount() { return links.length; } };
  const panel = { hidden: true, querySelector: () => group, contains: target => target === field };
  const elements = {
    "decree-link": bookmark, "copy-decree": copy, "share-decree": share,
    "share-options": panel, "share-url": field,
  };
  const document = {
    title, addEventListener: listen, createElement: () => ({}),
    getElementById: id => elements[id],
    querySelector: () => ({ textContent: " A & B? #42\r\nBcc: example " }),
  };
  let reset;
  script.runInNewContext({ document, navigator, clearTimeout() {}, setTimeout(fn) { reset = fn; } });
  return { bookmark, copy, share, panel, links, field, status, document, tick: () => reset() };
}

test("native sharing requires a click and neither success nor cancellation opens another menu", async () => {
  for (const cancel of [false, true]) {
    const calls = [];
    const page = loadPage({
      async share(data) {
        calls.push({ ...data });
        if (cancel) throw new DOMException("Cancelled", "AbortError");
      },
    });
    assert.equal(calls.length, 0);
    assert.equal(page.bookmark.hidden, true);
    await page.share.click();
    assert.deepEqual(calls, [{ title, text: question, url }]);
    assert.equal(page.panel.hidden, true);
    assert.equal(page.links.length, 0);
  }
});

test("fallback links encode the question as data and only get built once", async () => {
  const { share, panel, links, document } = loadPage({});
  assert.equal(links.length, 0);
  await share.click();
  assert.equal(share["aria-expanded"], "true");
  const addresses = Object.fromEntries(links.map(a => [a.textContent, new URL(a.href)]));
  assert.equal(addresses.Email.protocol, "mailto:");
  assert.deepEqual(Object.fromEntries(addresses.Email.searchParams), { subject: question, body: url });
  assert.equal(addresses.WhatsApp.searchParams.get("text"), question + " " + url);
  assert.equal(addresses.Telegram.searchParams.get("text"), question);
  assert.equal(addresses.Facebook.searchParams.get("u"), url);
  for (const name of ["Telegram", "LinkedIn", "X"]) assert.equal(addresses[name].searchParams.get("url"), url);
  for (const a of links.filter(a => a.textContent !== "Email")) {
    assert.equal(new URL(a.href).protocol, "https:");
    assert.equal(a.target, "_blank");
    assert.equal(a.rel, "noopener noreferrer");
  }
  document.keydown({ key: "Escape", target: share });
  assert.equal(panel.hidden, true);
  assert.equal(share.focused, true);
  await share.click();
  assert.equal(links.length, 6);
});

test("unavailable or denied native sharing opens the inline menu", async () => {
  for (const navigator of [
    { canShare: () => false, share() {} },
    { async share() { throw new DOMException("Denied", "NotAllowedError"); } },
  ]) {
    const { share, panel } = loadPage(navigator);
    await share.click();
    assert.equal(panel.hidden, false);
    await share.click();
    assert.equal(panel.hidden, true);
  }
});

test("copy writes just the permalink and briefly confirms success", async () => {
  const writes = [];
  const page = loadPage({ clipboard: { writeText: text => writes.push(text) } });
  assert.deepEqual(writes, []);
  await page.copy.click();
  assert.deepEqual(writes, [url]);
  assert.equal(page.panel.hidden, true);
  assert.equal(page.status.textContent, "Link copied");
  page.tick();
  assert.equal(page.status.textContent, "Copy link");
});

test("a missing or blocked clipboard selects the address for manual copying", async () => {
  for (const navigator of [{}, { clipboard: { async writeText() { throw new Error("Denied"); } } }]) {
    const { copy, field, panel, document, status } = loadPage(navigator);
    await copy.click();
    assert.equal(panel.hidden, false);
    assert.equal(field.value, url);
    assert.ok(field.focused && field.selected);
    document.keydown({ key: "Escape", target: field });
    assert.equal(panel.hidden, true);
    assert.equal(status.textContent, "Copy link");
  }
});

test("a blocked clipboard does not consume the next native share click", async () => {
  const calls = [];
  const page = loadPage({ share: data => calls.push(data.url) });
  await page.copy.click();
  assert.equal(page.field.selected, true);
  assert.deepEqual(calls, []);
  await page.share.click();
  assert.deepEqual(calls, [url]);
  assert.equal(page.panel.hidden, true);
});
