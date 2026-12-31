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
