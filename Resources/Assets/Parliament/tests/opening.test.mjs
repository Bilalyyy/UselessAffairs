import assert from 'node:assert/strict';
import test from 'node:test';
import { Vector3 } from 'three';
import { CameraDirector } from '../direction/camera';
import { openingAt, openingDuration } from '../direction/opening';
import { stations } from '../stage';

test('the Minister speaks before the seal opens', () => {
  assert.equal(openingAt(0).opacity, 0);
  for (const t of [1.44, 1.91, 2.49]) {
    const cue = openingAt(t);
    assert.equal(cue.caption, 'The House is now in session.');
    assert.ok(cue.voice > 0.9);
    assert.equal(cue.cabinetTime, 0);
  }
  for (const t of [1.1, 2.85]) {
    assert.equal(openingAt(t).caption, '');
    assert.equal(openingAt(t).voice, 0);
  }
  assert.equal(openingAt(6.33).cabinetTime, 0);
  assert.equal(openingAt(6.83).cabinetTime, 0.5);
});

test('the camera accelerates on the first strike and settles on the second', () => {
  const fov = (t) => openingAt(t).shot.fov;
  const glide = fov(7.68) - fov(8.34);
  const zoom = fov(8.34) - fov(9);
  assert.ok(glide > 0 && zoom > 3 * glide);
  assert.deepEqual(openingAt(9).shot, openingAt(10).shot);
});

test('the second clash rings out for half a second before a half-second fade', () => {
  assert.equal(openingDuration, 10);
  for (const reduced of [false, true]) {
    assert.equal(openingAt(9, reduced).opacity, 1);
    assert.equal(openingAt(9.5, reduced).opacity, 1);
    assert.equal(openingAt(9.75, reduced).opacity, 0.5);
    assert.equal(openingAt(10, reduced).opacity, 0);
    assert.deepEqual(openingAt(11, reduced), openingAt(10, reduced));
  }
});

test('the address keeps the face and both cymbals framed on wide and tall screens', () => {
  const director = new CameraDirector(openingAt(0).shot, () => {});
  for (const ratio of [16 / 9, 390 / 844]) {
    director.resize(ratio);
    for (const [t, width, bottom, top, depth] of [
      [1.85, 0.135, 1.71, 1.97, 0.12],
      [7.58, 0.11, 1.22, 1.49, 0.14],
      [8.34, 0.11, 1.22, 1.49, 0.14],
      [9, 0.11, 1.22, 1.49, 0.14],
    ]) {
      director.present(openingAt(t).shot, 1);
      director.camera.updateMatrixWorld();
      for (const x of [-width, width])
        for (const y of [bottom, top]) {
          const point = new Vector3(x, y, stations.minister.origin[2] - depth).project(director.camera);
          assert.ok(Math.abs(point.x) < 1 && Math.abs(point.y) < 1, 'clip at ' + t + 's, aspect ' + ratio);
        }
    }
  }
});

test('reduced motion cuts between still shots and retains the spoken caption', () => {
  assert.deepEqual(openingAt(0, true).shot, openingAt(6.8, true).shot);
  assert.deepEqual(openingAt(7.1, true).shot, openingAt(openingDuration, true).shot);
  assert.equal(openingAt(6.8, true).cabinetTime, 0);
  assert.equal(openingAt(7.1, true).cabinetTime, openingAt(openingDuration, true).cabinetTime);
  assert.equal(openingAt(8.34, true).effect, '[Cymbals clash twice]');
  assert.equal(openingAt(1.5, true).caption, 'The House is now in session.');
  assert.equal(openingAt(1.5, true).voice, 0);
});
