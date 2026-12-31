import assert from 'node:assert/strict';
import test from 'node:test';
import { seatedClips } from '../animation/seated';
import { impatient, sceptical, solemn } from '../animation/personalities';
import { models } from '../tools/export.mjs';

function tracks(clip) {
  return Object.fromEntries(clip.tracks.map((track) => [track.name, track]));
}

test('partial profiles inherit neutral gestures and never share mutable tracks', () => {
  const neutral = seatedClips();
  const custom = seatedClips({
    speaking: [
      [0, 0],
      [1, 8],
      [3.6, 0],
    ],
  });
  assert.deepEqual(custom.listening.tracks, neutral.listening.tracks);
  assert.deepEqual(custom.indignation.tracks, neutral.indignation.tracks);
  const base = tracks(neutral.speaking);
  const changed = tracks(custom.speaking);
  assert.notDeepEqual(changed['head.quaternion'], base['head.quaternion']);
  assert.deepEqual(changed['jaw.quaternion'], base['jaw.quaternion']);
  assert.notEqual(changed['jaw.quaternion'].values, base['jaw.quaternion'].values);
});

test('the gallery assigns each founding member their intended temperament', () => {
  assert.equal(models['sir-reginald-whitmore'].profile, solemn);
  assert.equal(models['margaret-holloway'].profile, impatient);
  assert.equal(models['eleanor-pritchard'].profile, sceptical);
});

test('distinct performances preserve breathing, eyelids and articulation', () => {
  const neutral = seatedClips();
  const profiles = Object.values(models).map(({ profile }) => seatedClips(profile));
  for (const { listening, speaking } of profiles) {
    for (const joint of ['chest', 'eyelidL', 'eyelidR']) {
      const key = joint + '.quaternion';
      assert.deepEqual(tracks(listening)[key], tracks(neutral.listening)[key]);
    }
    assert.deepEqual(tracks(speaking)['jaw.quaternion'], tracks(neutral.speaking)['jaw.quaternion']);
  }
  for (const [index, profile] of profiles.entries()) {
    for (const other of profiles.slice(index + 1)) {
      assert.notDeepEqual(profile.listening.tracks, other.listening.tracks);
      assert.notDeepEqual(profile.indignation.tracks, other.indignation.tracks);
    }
  }
});

test('each action starts and ends at rest and leaves the listening loop free to play', () => {
  for (const { profile } of [{}, ...Object.values(models)]) {
    const clips = seatedClips(profile);
    const loop = tracks(clips.listening);
    for (const clip of Object.values(clips)) {
      assert.equal(new Set(clip.tracks.map((t) => t.name)).size, clip.tracks.length);
      for (const track of clip.tracks) {
        if (clip !== clips.listening) assert.ok(!(track.name in loop));
        assert.equal(track.times[0], 0);
        assert.ok(Math.abs(track.times.at(-1) - clip.duration) < 1e-6);
        assert.ok(track.times.every((time, i) => i === 0 || time > track.times[i - 1]));
        assert.deepEqual(Array.from(track.values.slice(0, 4)), [0, 0, 0, 1]);
        assert.deepEqual(Array.from(track.values.slice(-4)), [0, 0, 0, 1]);
      }
    }
  }
});
