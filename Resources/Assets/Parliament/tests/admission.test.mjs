import assert from 'node:assert/strict';
import test from 'node:test';
import { prepareAdmission } from '../site/admission';

function gallery(t, { loadingTime = 0, enabled = true, captionNotice = '' } = {}) {
  const timers = new Map();
  const enter = { hidden: true };
  const status = { textContent: captionNotice };
  const note = {};
  const waiting = { querySelector: () => note };
  const root = {
    querySelector: selector => ({ '#enter': enter, '#voice-status': status, '#voice-wait': waiting })[selector],
  };
  const timer = (run, delay) => {
    assert.ok(!timers.has(delay));
    timers.set(delay, run);
    return delay;
  };
  const clear = id => timers.delete(id);
  globalThis.window = { setTimeout: timer, setInterval: timer, clearTimeout: clear, clearInterval: clear };
  globalThis.document = { hidden: false };
  t.after(() => {
    delete globalThis.window;
    delete globalThis.document;
  });
  t.mock.method(performance, 'now', () => loadingTime);
  let resolve;
  let voice;
  const recording = { settled: new Promise(done => { resolve = done; }), take: () => voice };
  const controls = prepareAdmission(root, enabled ? recording : undefined, 0);
  return {
    enter, status, note, waiting, controls, timers,
    async settle(available) {
      voice = available ? {} : undefined;
      resolve();
      await recording.settled;
    },
  };
}

test('admission remains closed until the verified voices are ready', async t => {
  const page = gallery(t);
  assert.equal(page.enter.hidden, true);
  assert.equal(page.waiting.hidden, false);
  const first = page.note.textContent;
  document.hidden = true;
  page.timers.get(8000)();
  assert.equal(page.note.textContent, first);
  document.hidden = false;
  page.timers.get(8000)();
  assert.notEqual(page.note.textContent, first);
  assert.equal(page.enter.hidden, true);
  await page.settle(true);
  assert.equal(page.waiting.hidden, true);
  assert.equal(page.enter.hidden, false);
  assert.equal(page.enter.textContent, 'Begin proceedings');
  assert.equal(page.timers.size, 0);
});

test('failed or unconfigured narration allows immediate captioned admission', async t => {
  const page = gallery(t);
  await page.settle(false);
  assert.equal(page.enter.hidden, false);
  assert.equal(page.enter.textContent, 'Begin captioned proceedings');
  assert.equal(page.waiting.hidden, true);
  assert.equal(page.timers.size, 0);
});

test('archive repairs preserve the notice and allow captions without a timer', t => {
  const captionNotice = 'Subtitles only. The Clerk is looking for the missing voices.';
  const page = gallery(t, { enabled: false, captionNotice });
  page.controls.suspend(true);
  page.controls.suspend(false);
  assert.equal(page.enter.hidden, false);
  assert.equal(page.status.textContent, captionNotice);
  assert.equal(page.waiting.hidden, true);
  assert.equal(page.timers.size, 0);
});

test('an archive with no configured narration does not start any timer', t => {
  const page = gallery(t, { enabled: false });
  assert.equal(page.enter.hidden, false);
  assert.equal(page.enter.textContent, 'Begin captioned proceedings');
  assert.equal(page.timers.size, 0);
});

test('the 90 second fallback includes scene preparation and does not discard a late delivery', async t => {
  const page = gallery(t, { loadingTime: 12000 });
  assert.equal(page.enter.hidden, true);
  page.timers.get(78000)();
  assert.equal(page.enter.hidden, false);
  assert.equal(page.enter.textContent, 'Begin captioned proceedings');
  assert.match(page.status.textContent, /delayed/);
  assert.equal(page.timers.size, 0);
  await page.settle(true);
  assert.equal(page.enter.textContent, 'Begin proceedings');
});

test('graphics recovery cannot open a pending gallery or admit visitors while suspended', async t => {
  const page = gallery(t);
  page.controls.suspend(true);
  assert.equal(page.waiting.hidden, true);
  page.controls.suspend(false);
  assert.equal(page.enter.hidden, true);
  page.controls.suspend(true);
  await page.settle(true);
  assert.equal(page.enter.hidden, true);
  page.controls.suspend(false);
  assert.equal(page.enter.hidden, false);
  assert.equal(page.enter.textContent, 'Begin proceedings');
});
