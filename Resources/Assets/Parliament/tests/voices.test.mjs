import test from 'node:test';
import assert from 'node:assert/strict';
import { AnimationMixer } from 'three';
import { seatedClips } from '../animation/seated';
import { seatedSkeleton } from '../characters/rig';
import { DebatePlayer, openingSeconds } from '../debate/player';
import { toast } from '../debate/toast';
import { AnimationDirector } from '../direction/animation';
import { articulation, durations, prepareVoices, Voices } from '../site/voices';

test('only complete, consistent audio may replace estimated timing', () => {
  const frames = '252000,516000,720000,660000,480000';
  const lengths = durations(frames, 109.5);
  assert.deepEqual(lengths, [10.5, 21.5, 30, 27.5, 20]);
  const player = new DebatePlayer(toast, lengths);
  assert.equal(player.duration, openingSeconds + 109.5);
  for (const [turn, start] of [0, 10.5, 32, 62, 89.5, 109.5].entries()) {
    player.seek(start + openingSeconds - 0.001);
    assert.equal(player.moment.turn, turn);
    player.seek(start + openingSeconds);
    assert.equal(player.moment.turn, turn + 1);
  }
  assert.throws(() => durations(frames, 90));
  for (const header of ['', '0,1,2,3,4', '24000,24000,24000,24000', '1,2,3,4,NaN', '-1,1,2,3,4']) {
    assert.throws(() => durations(header, 0));
  }
  assert.throws(() => new DebatePlayer(toast, [8, 9, 10, 11, -1]));
});

test('the audio clock survives a delayed frame, mute, suspension, seek and replay', () => {
  const gain = { gain: { value: 1 }, connect() {} };
  const calls = [];
  const context = {
    currentTime: 3,
    state: 'running',
    createGain: () => gain,
    createBufferSource: () => ({
      connect() {}, disconnect() {}, start: (...args) => calls.push(args), stop: () => calls.push('stop'),
    }),
  };
  const voices = new Voices(context, {}, []);
  voices.sync(0, true);
  assert.deepEqual(calls[0], [11, 0]);
  context.currentTime += 23.42;
  assert.equal(voices.time, 23.42);
  voices.muted = true;
  assert.equal(gain.gain.value, 0);
  voices.sync(23.42, false);
  assert.equal(voices.time, undefined);
  assert.equal(calls.at(-1), 'stop');
  context.currentTime = 50;
  voices.sync(54, true);
  assert.deepEqual(calls.at(-1), [50, 46]);
  assert.equal(voices.time, 54);
  voices.sync(0, true);
  assert.deepEqual(calls.at(-1), [58, 0]);
  context.state = 'suspended';
  assert.equal(voices.time, undefined);
  assert.equal(voices.unavailable, true);
  assert.equal(calls.at(-1), 'stop');
});

test('a rejected audio start never tries to stop an unstarted source', () => {
  const voices = new Voices({
    state: 'running',
    currentTime: 1,
    createGain: () => ({ connect() {} }),
    createBufferSource: () => ({
      start() { throw new Error('Playback refused'); },
      stop() { assert.fail('Cannot stop an unstarted source'); },
    }),
  }, {}, []);
  voices.sync(0, true);
  assert.equal(voices.time, undefined);
  assert.equal(voices.unavailable, true);
  voices.stop();
});

test('the jaw follows local signal energy only on the speaking member', () => {
  const samples = new Float32Array(24000);
  samples.fill(0.2, 4000, 12000);
  const open = articulation(samples, 24000, 0.25);
  assert.equal(open, 1);
  assert.equal(articulation(samples, 24000, 0.75), 0);
  const skeleton = seatedSkeleton();
  const mixer = new AnimationMixer(skeleton.bones[0]);
  const clips = seatedClips();
  const director = new AnimationDirector(mixer, {
    listening: mixer.clipAction(clips.listening),
    speaking: mixer.clipAction(clips.speaking),
    indignation: mixer.clipAction(clips.indignation),
  });
  const player = new DebatePlayer(toast);
  player.seek(9);
  const jaw = skeleton.getBoneByName('jaw');
  director.pose('motion', { ...player.moment, jaw: open }, 9);
  assert.ok(jaw.rotation.x > 0.13);
  director.pose('motion', { ...player.moment, jaw: 0 }, 9);
  assert.equal(jaw.rotation.x, 0);
  director.pose('speaker', { ...player.moment, jaw: open }, 9);
  assert.equal(jaw.rotation.x, 0);
});

test('only the matching public Tigris object may be requested, without credentials', async t => {
  const url = 'https://voices-test.t3.tigrisfiles.io/parliament/2000001/' + 'f'.repeat(64) + '.mp3';
  const frames = '24000,24000,24000,24000,24000';
  let closed = 0;
  globalThis.AudioContext = class {
    async close() { closed++; }
    async resume() {}
  };
  t.after(() => { delete globalThis.AudioContext; });
  const fetch = t.mock.method(globalThis, 'fetch', async () => { throw new TypeError('CORS'); });
  for (const invalid of [url.replace('2000001', '2000002'), url + '?token=x', url.replace('https:', 'http:'),
    url.replace('.io/', '.io.example/'), url.replace('voices-test', 'user@host')]) {
    assert.equal(prepareVoices(2000001, invalid, frames), undefined);
  }
  assert.equal(fetch.mock.callCount(), 0);
  const failed = prepareVoices(2000001, url, frames);
  await failed.settled;
  assert.equal(closed, 1);
  assert.equal(failed.take(), undefined);
  assert.equal(fetch.mock.callCount(), 1);
  const [requested, options] = fetch.mock.calls[0].arguments;
  assert.equal(requested, url);
  assert.equal(options.integrity, 'sha256-' + Buffer.alloc(32, 255).toString('base64'));
  assert.equal(options.credentials, 'omit');
  assert.equal(options.redirect, 'error');
  assert.equal(options.referrerPolicy, 'no-referrer');

  // A stalled bucket must not hold up the opening or switch clocks mid-debate.
  fetch.mock.mockImplementation(() => new Promise(() => {}));
  const stalled = prepareVoices(2000001, url, frames);
  stalled.unlock();
  assert.equal(stalled.take(), undefined);
  assert.equal(fetch.mock.calls[1].arguments[1].signal.aborted, false, 'a later replay can still use the track');
  stalled.cancel();
  assert.equal(fetch.mock.calls[1].arguments[1].signal.aborted, true);
});
