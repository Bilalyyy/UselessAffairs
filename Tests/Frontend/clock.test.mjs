import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Script } from "node:vm";

const source = new URL("../../Public/assets/consultations/clock.js", import.meta.url);
const script = new Script(readFileSync(source, "utf8"), { filename: source.pathname });

function openBallot(seconds, { voted = false, href = "/consultations/42" } = {}) {
  let now = 0;
  let tick;
  const row = {
    classList: { toggle(name, enabled) { row[name] = enabled; } },
  };
  const clock = {
    dataset: { seconds: String(seconds) },
    closest: selector => selector === ".dates" ? row : null,
  };
  const button = voted ? null : { setAttribute(name) { this[name] = true; } };
  const location = { href, reload() { this.reloaded = this.href; } };
  const elements = { "[data-seconds]": clock, "form button": button };
  script.runInNewContext({
    document: { querySelector: selector => elements[selector] ?? null },
    performance: { now: () => now },
    window: { location, setTimeout(callback) { tick = callback; } },
  });
  return {
    row, clock, button, location,
    advance(seconds) { now += seconds * 1000; tick(); },
  };
}

test("the entire closing line changes at exactly three hours without a reload", () => {
  const ballot = openBallot(10_801);
  assert.equal(ballot.row["closing-soon"], false);
  ballot.advance(1);
  assert.equal(ballot.clock.textContent, "03:00:00 remaining");
  assert.equal(ballot.row["closing-soon"], true);
});

test("a late visitor sees the warning until the poll closes", () => {
  const ballot = openBallot(60);
  assert.equal(ballot.row["closing-soon"], true);
  ballot.advance(59);
  assert.equal(ballot.clock.textContent, "00:00:01 remaining");
  assert.equal(ballot.row["closing-soon"], true);
  ballot.advance(1);
  assert.equal(ballot.row["closing-soon"], false);
  assert.equal(ballot.clock.textContent, "Consultation closed");
  assert.equal(ballot.button.disabled, true);
  assert.equal(ballot.location.reloaded, "/consultations/42");
});

test("a voter without a form still reaches the report after a delayed tick", () => {
  const ballot = openBallot(10_801, { voted: true });
  ballot.advance(10_805);
  assert.equal(ballot.row["closing-soon"], false);
  assert.equal(ballot.location.reloaded, "/consultations/42");
});

test("closure preserves the current ballot route, archive page and scroll target", () => {
  for (const path of ["/consultations", "/consultations/42"]) {
    for (const voted of [false, true]) {
      const href = path + "?page=2&through=40#consultation-register";
      const ballot = openBallot(60, { href, voted });
      ballot.advance(59);
      assert.equal(ballot.location.reloaded, undefined);
      ballot.advance(1);
      assert.equal(ballot.location.reloaded, href);
    }
  }
});
