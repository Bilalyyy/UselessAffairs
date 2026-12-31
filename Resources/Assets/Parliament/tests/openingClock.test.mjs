import assert from 'node:assert/strict';
import test from 'node:test';
import { openingDuration } from '../direction/opening';
import { OpeningClock } from '../preview/openingClock';

function recording() {
  return { currentTime: 0, ended: false, error: null, play: async () => {}, pause() {} };
}

test('a stalled stream yields to silent playback without skipping the reveal or playing late', () => {
  const audio = recording();
  const clock = new OpeningClock(audio);
  let paused = false;
  audio.pause = () => { paused = true; };
  clock.play(0);
  audio.currentTime = 4;
  clock.advance(4000);
  clock.advance(5999);
  assert.equal(clock.silent, false);
  clock.advance(6000);
  assert.equal(paused, true);
  assert.equal(clock.silent, true);
  assert.equal(clock.time, 4);
  audio.currentTime = 5;
  clock.advance(12000);
  assert.equal(clock.time, openingDuration);
});

test('a voluntary pause does not count towards the audio stall timeout', () => {
  const audio = recording();
  const clock = new OpeningClock(audio);
  clock.play(0);
  clock.advance(1000);
  clock.pause();
  clock.play(60000);
  clock.advance(61500);
  audio.currentTime = 0.5;
  clock.advance(62000);
  assert.equal(clock.silent, false);
  assert.equal(clock.time, 0.5);
});

test('a decoder failure continues from the last frame and excludes suspended time', () => {
  const audio = recording();
  const clock = new OpeningClock(audio);
  clock.play(100);
  audio.currentTime = 8.25;
  clock.advance(8400);
  assert.equal(clock.time, 8.25);
  audio.error = new Error('Decode failed');
  clock.advance(8500);
  assert.equal(clock.silent, true);
  assert.equal(clock.time, 8.35);
  clock.pause();
  clock.play(60000);
  clock.advance(61650);
  assert.equal(clock.time, openingDuration);
});

test('resuming between the end of the track and the next frame never restarts the address', () => {
  const audio = recording();
  const clock = new OpeningClock(audio);
  clock.play(0);
  audio.ended = true;
  audio.play = () => assert.fail('ended track restarted');
  clock.pause();
  clock.play(12000);
  clock.advance(12010);
  assert.equal(clock.time, openingDuration);
});

test('only the current playback request can switch to silent mode', async () => {
  const audio = recording();
  const clock = new OpeningClock(audio);
  audio.play = () => Promise.reject(new Error('Playback blocked'));
  clock.play(0);
  clock.pause();
  await Promise.resolve();
  assert.equal(clock.silent, false);
  clock.play(1000);
  await Promise.resolve();
  clock.advance(2500);
  assert.equal(clock.silent, true);
  assert.equal(clock.time, 1.5);
  clock.reset();
  assert.equal(clock.silent, false);
  assert.equal(clock.time, 0);
});
