import assert from 'node:assert/strict';
import test from 'node:test';
import { prepareVoices } from '../site/voices';
import { followRecording } from '../site/recording';

const number = 2998634;
const delivered = {
  number, pending: false, cost: 'M$ 5,076', frames: '24000,24000,24000,24000,24000',
  recording: 'https://test-voices.t3.tigrisfiles.io/parliament/2998634/' + 'a'.repeat(64) + '.mp3',
};

function gallery(t) {
  const timers = new Map();
  const requests = [];
  const events = new Map();
  const page = {
    hidden: false,
    addEventListener(name, fn) { events.set(name, fn); },
    removeEventListener(name) { events.delete(name); },
    visibility(hidden) { page.hidden = hidden; events.get('visibilitychange')?.(); },
    async tick(ms = 15000) {
      const fn = timers.get(ms);
      assert.ok(fn, 'expected a scheduled check');
      timers.delete(ms);
      await fn();
    },
    setTimeout(fn, ms) { timers.set(ms, fn); return ms; },
    requests, timers, reply: null, failDownload: false,
  };
  globalThis.window = globalThis.document = page;
  globalThis.AudioContext = class {
    async close() {}
    async resume() {}
    async decodeAudioData() { return { duration: 5 }; }
    createGain() { return { connect() {} }; }
  };
  t.after(() => {
    delete globalThis.window;
    delete globalThis.document;
    delete globalThis.AudioContext;
  });
  t.mock.method(globalThis, 'clearTimeout', id => timers.delete(id));
  t.mock.method(globalThis, 'fetch', async (url, opts) => {
    requests.push(url);
    assert.equal(opts.credentials, 'omit');
    if (url === delivered.recording) {
      if (page.failDownload) throw new TypeError('Unavailable');
      return { ok: true, headers: new Headers({ 'content-type': 'audio/mpeg' }),
        arrayBuffer: async () => new ArrayBuffer(100) };
    }
    assert.equal(url, '/parliament/2998634/recording');
    assert.equal(opts.cache, 'no-store');
    return { ok: !!page.reply, status: page.reply ? 200 : page.failure ?? 503, json: async () => page.reply };
  });
  return page;
}

test('a late delivery is available for replay without changing the captioned performance', async t => {
  const page = gallery(t);
  const track = prepareVoices(number, undefined, undefined, true);
  track.unlock();
  assert.equal(track.take(), undefined);
  await page.tick(); // temporary outage
  page.reply = { ...delivered, number: number + 1 };
  await page.tick();
  assert.equal(track.take(), undefined);
  page.reply = { number, pending: true };
  await page.tick();
  page.visibility(true);
  assert.equal(page.timers.has(15000), false);
  page.reply = delivered;
  page.visibility(false);
  assert.equal(await track.settled, delivered.cost);
  assert.deepEqual(track.take().lengths, [1, 1, 1, 1, 1]);
  assert.equal(page.requests.length, 5);
  assert.equal(page.requests.at(-1), delivered.recording);
  assert.equal(page.timers.size, 0);
});

test('an unavailable MP3 leaves the posted cost intact', async t => {
  const page = gallery(t);
  page.failDownload = true;
  page.reply = delivered;
  const track = prepareVoices(number, undefined, undefined, true);
  await page.tick();
  assert.equal(await track.settled, delivered.cost);
  assert.equal(track.take(), undefined);
  assert.equal(page.timers.size, 0);
});

test('a withdrawn replay ends the wait without retrying or contacting storage', async t => {
  const page = gallery(t);
  for (const status of [404, 410]) {
    page.failure = status;
    const track = prepareVoices(number, undefined, undefined, true);
    await page.tick();
    assert.equal(await track.settled, undefined);
    assert.equal(track.take(), undefined);
    assert.equal(page.timers.size, 0);
  }
  assert.deepEqual(page.requests, Array(2).fill('/parliament/2998634/recording'));
});

test('expiry, cancellation and the local deadline stop polling', async t => {
  const page = gallery(t);
  const controller = new AbortController();
  page.reply = { number, pending: false };
  const expired = followRecording(number, controller.signal);
  await page.tick();
  assert.deepEqual(await expired, page.reply);
  const deadline = followRecording(number, controller.signal);
  await page.tick(31 * 60000);
  assert.equal(await deadline, undefined);
  const cancelled = followRecording(number, controller.signal);
  controller.abort();
  assert.equal(await cancelled, undefined);
  assert.equal(page.requests.length, 1);
  assert.equal(page.timers.size, 0);
});

test('a failed final attempt releases the gallery with the repair notice', async t => {
  const page = gallery(t);
  page.reply = { number, pending: false, repairNotice: 'Subtitles only.' };
  const track = prepareVoices(number, undefined, undefined, true);
  await page.tick();
  await track.settled;
  assert.equal(track.take(), undefined);
  assert.equal(track.repairNotice, page.reply.repairNotice);
  assert.equal(page.timers.size, 0);
  assert.equal(page.requests.length, 1);
});
