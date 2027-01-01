import test from 'node:test';
import assert from 'node:assert/strict';
import { IndignationSounds, cues } from '../audio/indignation';
import { seatedClips } from '../animation/seated';
import { DebatePlayer } from '../debate/player';
import { toast } from '../debate/toast';
import { broadcast } from '../preview/broadcast';
import { memberIDs } from '../preview/roster';
import { models } from '../tools/export.mjs';

const pencil = 'eleanor-pritchard';
const stamp = 'victoria-langley';
const ruler = 'arthur-pennington';

async function setup(t, ids, missing) {
  const played = [];
  const fetch = t.mock.method(globalThis, 'fetch', async url => ({
    ok: url !== missing, arrayBuffer: () => url,
  }));
  const effects = new IndignationSounds(ids);
  const context = {
    state: 'running',
    async resume() { this.state = 'running'; },
    async decodeAudioData(url) { return { url }; },
    createGain: () => ({ gain: {}, connect() {} }),
    createBufferSource: () => ({
      connect(node) { this.volume = node.gain; },
      start() { this.level = this.volume.value; played.push(this); },
      stop() { this.stopped = true; },
      disconnect() {},
    }),
  };
  effects.enable(context);
  await new Promise(resolve => setImmediate(resolve));
  return { context, effects, played, fetch };
}

test('each member has a distinct sound with markers inside the exported gesture', async t => {
  assert.deepEqual(Object.keys(cues).sort(), [...memberIDs].sort());
  assert.equal(new Set(memberIDs.map(id => cues[id].url)).size, 10);
  const { effects, played } = await setup(t, memberIDs);
  for (const id of memberIDs) {
    const cue = cues[id];
    const { duration } = seatedClips(models[id].profile).indignation;
    assert.ok(cue.at.every((time, i) => time > (cue.at[i - 1] ?? 0) && time < duration));
    const start = played.length;
    for (let frame = 0; frame < 24 * duration; frame++) {
      effects.advance(id, frame / 24, (frame + 1) / 24);
    }
    assert.equal(played.length - start, id === pencil ? 2 : 1);
    for (const source of played.slice(start)) {
      assert.equal(source.buffer.url, cue.url);
      assert.equal(source.level, cue.gain);
      assert.ok(source.level > 0 && source.level < 0.4);
    }
  }
});

test('a missing file, mute and an interrupted device cannot affect other members', async t => {
  const { effects, played, fetch, context } = await setup(t, [stamp, pencil, ruler], cues[ruler].url);
  assert.deepEqual(fetch.mock.calls.map(call => call.arguments[0]), [stamp, pencil, ruler].map(id => cues[id].url));
  effects.advance(ruler, 0, 2.1);
  effects.advance(pencil, 0, 1.5);
  assert.equal(played.length, 1, 'a delayed frame must not stack both taps');
  effects.muted = true;
  assert.ok(played[0].stopped);
  effects.advance(stamp, 0, 1);
  effects.muted = false;
  context.state = 'suspended';
  effects.advance(stamp, 0, 1);
  effects.enable();
  assert.equal(context.state, 'running');
  assert.equal(fetch.mock.callCount(), 3, 'resuming must reuse the decoded clips');
  effects.advance(stamp, 1, 0);
  assert.equal(played.length, 1);
  effects.advance(stamp, 0, 1);
  assert.equal(played[1].buffer.url, cues[stamp].url);
});

test('only forward cutaways sound, with the selected listener and that member’s clip duration', async t => {
  const { effects, played } = await setup(t, [pencil, stamp, ruler]);
  const player = new DebatePlayer(toast, [12, 12, 12, 12, 12]);
  const seek = { style: { setProperty() {} }, setAttribute() {} };
  const panel = { hidden: false, querySelector: s => s === 'input' ? seek : {} };
  const saved = globalThis.document;
  globalThis.document = { querySelector: () => panel };
  t.after(() => {
    if (saved === undefined) delete globalThis.document;
    else globalThis.document = saved;
  });
  function actor(id) {
    const { duration } = seatedClips(models[id].profile).indignation;
    let time = 0;
    return {
      id, indignationTime: () => time, indignationDuration: duration,
      animation: { pose(seat, moment) {
        time = moment.reaction?.seat === seat ? moment.reaction.progress * duration : 0;
      } },
    };
  }
  const cast = { opposition: actor(pencil), motion: actor(stamp), speaker: actor(ruler) };
  const show = broadcast(player, cast, { present() {} }, () => show.draw(false), { effects });
  const play = (seconds, reduced = false) => {
    for (let i = 0; i < seconds * 24; i++) show.advance(1 / 24, reduced);
  };
  play(16);
  assert.equal(played.length, 1);
  show.togglePlayback();
  assert.ok(played[0].stopped);
  show.togglePlayback();
  play(1);
  assert.equal(played.length, 2);
  seek.valueAsNumber = 15;
  seek.oninput();
  seek.valueAsNumber = 17;
  seek.oninput();
  assert.equal(played.length, 2);
  play(52);
  assert.deepEqual(played.map(source => source.buffer.url), [pencil, pencil, stamp, ruler].map(id => cues[id].url));
  player.restart();
  // The ruler lands just before the camera cuts back at 53.56s.
  seek.valueAsNumber = 53.43;
  seek.oninput();
  show.advance(0.16, false);
  assert.equal(played.length, 5);
  assert.equal(played.at(-1).buffer.url, cues[ruler].url);
  seek.valueAsNumber = 53.43;
  seek.oninput();
  show.advance(1, false);
  assert.equal(played.length, 5, 'do not catch up after a long stall');
  player.restart();
  play(70, true);
  assert.equal(played.length, 5);
});
