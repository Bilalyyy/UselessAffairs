import test from 'node:test';
import assert from 'node:assert/strict';
import { readSitting } from '../site/record';
import { broadcast } from '../preview/broadcast';
import { DebatePlayer } from '../debate/player';

const cast = { motion: 'Arthur Pennington', opposition: 'Florence Beckett', speaker: 'Harold Finch' };
const question = 'Are two “single” socks a pair?';
const lines = [
  'I submit a pair.',
  'The colours differ.',
  'Only at night.',
  'It is noon.',
  'Adjourned until dusk.',
];

function record(dataset = {}, speeches = lines, text = question) {
  return {
    dataset: { sitting: '2920004', ...cast, ...dataset },
    querySelector: (selector) => (selector === 'h1' ? { textContent: text } : null),
    querySelectorAll: (selector) =>
      selector === 'ol > li' ? speeches.map((textContent) => ({ textContent })) : [],
  };
}

test('the public adapter keeps the recorded question, cast and five speeches through replay', () => {
  const sitting = readSitting(record());
  assert.deepEqual(sitting, { number: 2920004, question, cast, lines });
  const player = new DebatePlayer(sitting);
  const heard = [];
  for (let t = 0; t < player.duration; t++) {
    player.seek(t);
    const { floor, caption } = player.moment;
    if (floor) heard[player.moment.turn - 1] = [sitting.cast[floor], caption];
  }
  assert.deepEqual(
    heard,
    [cast.motion, cast.opposition, cast.motion, cast.opposition, cast.speaker].map((name, i) => [
      name,
      lines[i],
    ]),
  );
  player.restart();
  player.seek(8);
  assert.equal(player.moment.caption, lines[0]);
});

test('incomplete or inconsistent public records never fall back to a rehearsal', () => {
  for (const invalid of [
    record({ sitting: 'NaN' }),
    record({ sitting: '-2' }),
    record({ sitting: '1.5' }),
    record({ motion: '../other' }),
    record({ speaker: cast.opposition }),
    record({ opposition: undefined }),
    record({}, lines.slice(0, -1)),
    record({}, [...lines, 'Surplus']),
    record({}, [' ', ...lines.slice(1)]),
    record({}, lines, ' '),
  ])
    assert.throws(() => readSitting(invalid));
});

test('the closing statement follows playback through adjournment, seeking and replay', () => {
  const player = new DebatePlayer(readSitting(record()));
  const closing = { hidden: true };
  const seek = { style: { setProperty() {} }, setAttribute() {} };
  const toggle = {};
  const panel = {
    querySelector(selector) {
      return { '#adjournment': closing, '#toggle': toggle, input: seek }[selector] ?? {};
    },
  };
  const saved = globalThis.document;
  globalThis.document = { querySelector: () => panel };
  try {
    const show = broadcast(player, {}, { present() {} }, () => show.draw(true));
    show.draw(true);
    assert.equal(closing.hidden, true);
    show.advance(player.duration, true);
    assert.equal(closing.hidden, false);
    seek.valueAsNumber = 0;
    seek.oninput();
    assert.equal(closing.hidden, true);
    seek.valueAsNumber = player.duration;
    seek.oninput();
    assert.equal(closing.hidden, false);
    toggle.onclick();
    assert.equal(closing.hidden, true);
  } finally {
    if (saved === undefined) delete globalThis.document;
    else globalThis.document = saved;
  }
});

test('music shares the broadcast controls and only Replay requests a new score', t => {
  const player = new DebatePlayer(readSitting(record()));
  const mute = { hidden: true };
  const seek = { style: { setProperty() {} }, setAttribute() {} };
  const panel = {
    querySelector(selector) {
      return { '#mute-voices': mute, '#toggle': { focus() {} }, input: seek }[selector] ?? {};
    },
  };
  const saved = globalThis.document;
  globalThis.document = { querySelector: () => panel };
  t.after(() => {
    if (saved === undefined) delete globalThis.document;
    else globalThis.document = saved;
  });
  const music = {
    unavailable: false, select: t.mock.fn(), stop: t.mock.fn(),
    sync: t.mock.fn((clock, suspended, narrated) => [clock.ended, suspended, narrated]),
  };
  const voice = {
    unavailable: false, sync() {}, stop() {}, jaw() {},
    get time() {
      this.unavailable = true;
      return undefined;
    },
  };
  const show = broadcast(player, {}, { present() {} }, () => show.syncAudio(false), { voice, music });
  show.open(true);
  show.syncAudio(false);
  show.draw(true);
  assert.deepEqual(music.sync.mock.calls.at(-1).result, [false, false, true]);
  assert.ok(voice.muted && music.muted);
  mute.onclick();
  assert.equal(voice.muted, false);
  assert.equal(music.muted, false);
  show.advance(0.1, true);
  assert.deepEqual(music.sync.mock.calls.at(-1).result, [false, false, false]);
  show.advance(0.1, true);
  assert.equal(music.sync.mock.callCount(), 2);
  assert.equal(mute.hidden, false);
  show.togglePlayback();
  show.togglePlayback();
  show.advance(player.duration, true);
  assert.deepEqual(music.sync.mock.calls.at(-1).result, [true, false, false]);
  assert.equal(music.select.mock.callCount(), 0);
  show.togglePlayback();
  assert.equal(music.select.mock.callCount(), 1);
  assert.deepEqual(music.sync.mock.calls.at(-1).result, [false, false, false]);
  show.close();
  assert.equal(music.stop.mock.callCount(), 1);
});

test('late narration can change the clock only on Replay and inherits the current mute setting', t => {
  const player = new DebatePlayer(readSitting(record()));
  const mute = {};
  const seek = { style: { setProperty() {} }, setAttribute() {} };
  const panel = {
    querySelector(selector) {
      return { '#mute-voices': mute, '#toggle': { focus() {} }, input: seek }[selector] ?? {};
    },
  };
  const saved = globalThis.document;
  globalThis.document = { querySelector: () => panel };
  t.after(() => {
    if (saved === undefined) delete globalThis.document;
    else globalThis.document = saved;
  });
  const replay = t.mock.fn();
  const show = broadcast(player, {}, { present() {} }, () => show.draw(true), { replay });
  show.open(false);
  mute.onclick();
  show.togglePlayback();
  show.togglePlayback();
  show.advance(player.duration, true);
  assert.equal(replay.mock.callCount(), 0);
  show.togglePlayback();
  assert.equal(replay.mock.callCount(), 1);
  assert.deepEqual(replay.mock.calls[0].arguments, [true]);
});
