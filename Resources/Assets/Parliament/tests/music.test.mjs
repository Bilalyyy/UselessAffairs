import test from 'node:test';
import assert from 'node:assert/strict';
import { statSync } from 'node:fs';
import { DebatePlayer, openingSeconds } from '../debate/player';
import { toast } from '../debate/toast';
import { ChamberMusic } from '../site/music';

function fixture(t, random = () => 0) {
  const sources = [];
  const gains = [];
  const context = {
    currentTime: 10,
    async resume() {},
    async decodeAudioData(url) {
      return { url, duration: url.endsWith('-Loop.mp3') ? 60 : 7 };
    },
    createGain() {
      const changes = [];
      const gain = { changes, setValueAtTime() {}, setTargetAtTime: (...args) => changes.push(args) };
      gains.push(gain);
      return { gain, connect() {} };
    },
    createBufferSource() {
      return {
        connect() {}, disconnect() {},
        start(time, offset) { sources.push(this); this.offset = offset; },
        stop() { this.stopped = true; },
      };
    },
  };
  const fetch = t.mock.method(globalThis, 'fetch', async url => ({ ok: true, arrayBuffer: () => url }));
  const music = new ChamberMusic(context, random);
  const player = new DebatePlayer(toast);
  return { player, music, sources, context, gains, fetch };
}

test('one local pair per viewing, with a fresh draw and no music during the address', async t => {
  const draws = [0, 0.5, 0.999];
  const { music, player, fetch, sources } = fixture(t, () => draws.shift());
  for (const score of ['Royal', 'Formalities', 'Importance']) {
    player.restart();
    const count = sources.length;
    await music.select();
    assert.equal(sources.length, count);
    music.sync(player, false, false);
    player.seek(player.duration);
    music.sync(player, false, false);
    const [loop, finale] = sources.slice(count);
    assert.equal(loop.loop, true);
    assert.equal(loop.stopped, true);
    assert.equal(finale.loop, false);
    assert.equal(loop.buffer.url, '/assets/parliament/music/' + score + '-Loop.mp3');
    assert.equal(finale.buffer.url, '/assets/parliament/music/' + score + '-Finale.mp3');
    for (const { buffer } of [loop, finale]) {
      assert.ok(statSync('../../../Public' + buffer.url).size > 0);
    }
  }
  assert.equal(fetch.mock.callCount(), 6);
  for (const { arguments: [, options] } of fetch.mock.calls) {
    assert.equal(options.mode, 'same-origin');
    assert.equal(options.credentials, 'omit');
    assert.equal(options.redirect, 'error');
  }
});

test('music follows narration, pause and seeking across loop boundaries without another draw', async t => {
  const { music, player, sources, gains, context, fetch } = fixture(t);
  await music.select();
  music.muted = true;
  music.sync(player, false, true);
  assert.equal(gains[0].value, 0);
  const [opening, speech, fade] = gains[1].changes;
  assert.ok(speech[0] < opening[0]);
  assert.ok(speech[1] < context.currentTime + openingSeconds);
  assert.equal(fade[0], 0);
  assert.ok(fade[1] < context.currentTime + player.duration);
  music.muted = false;
  assert.equal(gains[0].value, 1);
  player.toggle();
  music.sync(player, false, true);
  assert.ok(sources[0].stopped);
  player.seek(67);
  music.sync(player, false, true);
  assert.equal(sources.length, 1);
  player.toggle();
  music.sync(player, false, true);
  assert.equal(sources[1].offset, 7);
  assert.equal(gains.at(-1).changes[0][0], speech[0]);
  music.sync(player, false, false);
  assert.equal(gains.at(-1).changes[0][0], opening[0]);
  assert.equal(fetch.mock.callCount(), 2);
});

test('the finale resumes after suspension and cannot repeat until another adjournment', async t => {
  const { music, player, sources, context } = fixture(t);
  await music.select();
  player.seek(player.duration);
  music.sync(player, false, false);
  context.currentTime += 2;
  music.sync(player, true, false);
  assert.ok(sources[0].stopped);
  context.currentTime += 20;
  music.sync(player, false, false);
  assert.equal(sources[1].offset, 2);
  context.currentTime += 6;
  music.sync(player, false, false);
  music.sync(player, false, false);
  assert.equal(sources.length, 2);
  player.seek(12);
  music.sync(player, false, false);
  player.seek(player.duration);
  music.sync(player, false, false);
  assert.equal(sources[2].offset, 0);
  music.stop();
  assert.ok(sources[2].stopped);
});

test('late decoding uses the current playhead and cannot leak across pause or replay', async t => {
  const draws = [0, 0.5, 0.999];
  const { music, player, sources, fetch } = fixture(t, () => draws.shift());
  const first = music.select();
  music.sync(player, false, false);
  player.seek(14);
  await first;
  assert.equal(sources[0].offset, 14);
  const second = music.select();
  music.sync(player, false, false);
  music.sync(player, true, false);
  await second;
  assert.equal(sources.length, 1);
  music.sync(player, false, false);
  const last = music.select();
  music.sync(player, false, false);
  music.stop();
  await last;
  assert.equal(sources.length, 2);
  assert.ok(sources.every(source => source.stopped));
  assert.equal(fetch.mock.calls.at(-1).arguments[1].signal.aborted, true);
});

test('a missing finale disables only the score and the next viewing can recover', async t => {
  const { music, player, fetch, sources } = fixture(t);
  fetch.mock.mockImplementationOnce(async () => ({ ok: true, arrayBuffer: () => 'Loop' }));
  fetch.mock.mockImplementationOnce(async () => ({ ok: false }));
  await music.select();
  music.sync(player, false, true);
  player.advance(10);
  assert.equal(music.unavailable, true);
  assert.equal(sources.length, 0);
  assert.equal(player.time, 10);
  await music.select();
  music.sync(player, false, true);
  assert.equal(sources[0].offset, 10);
});

test('a repeated draw reuses the decoded pair but restarts both cues', async t => {
  const { music, player, sources, context, fetch } = fixture(t);
  await music.select();
  music.sync(player, false, false);
  player.seek(player.duration);
  music.sync(player, false, false);
  context.currentTime += 2;
  const replay = music.select();
  player.restart();
  music.sync(player, false, false);
  await replay;
  player.seek(player.duration);
  music.sync(player, false, false);
  assert.equal(fetch.mock.callCount(), 2);
  assert.ok(sources[1].stopped);
  assert.equal(sources[2].buffer, sources[0].buffer);
  assert.equal(sources[3].buffer, sources[1].buffer);
  assert.equal(sources[3].offset, 0);
});

test('a slow previous selection cannot replace the score for a new viewing', async t => {
  const draws = [0, 0.5];
  const { music, player, sources, fetch } = fixture(t, () => draws.shift());
  let release;
  fetch.mock.mockImplementationOnce(url => new Promise(resolve => {
    release = () => resolve({ ok: true, arrayBuffer: () => url });
  }));
  const first = music.select();
  await music.select();
  release();
  await first;
  music.sync(player, false, false);
  assert.equal(sources[0].buffer.url, '/assets/parliament/music/Formalities-Loop.mp3');
});
