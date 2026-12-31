import test from 'node:test';
import assert from 'node:assert/strict';
import { Matrix4, Vector3 } from 'three';
import { drawLink, rehearsalCast } from '../preview/draw';
import { seatMembers } from '../preview/cast';
import { desksFor, handContacts, memberIDs, resolveCast, roster, seats } from '../preview/roster';
import { stations } from '../stage';
import { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { exportMember, models } from '../tools/export.mjs';
import { joints } from '../characters/rig';

const cast = { motion: 'Victoria Langley', opposition: 'Sir Reginald Whitmore', speaker: 'Florence Beckett' };

test('all 720 assignments preserve the three appointments, their desk heights and contacts', () => {
  const seen = new Set();
  for (const motion of memberIDs)
    for (const opposition of memberIDs)
      for (const speaker of memberIDs) {
        if (new Set([motion, opposition, speaker]).size !== 3) continue;
        const ids = resolveCast({
          motion: roster[motion].name,
          opposition: roster[opposition].name,
          speaker: roster[speaker].name,
        });
        assert.deepEqual(ids, { motion, opposition, speaker });
        const heights = desksFor(ids);
        for (const seat of seats) {
          const id = ids[seat];
          const contacts = handContacts(id);
          assert.equal(contacts.length, roster[id].hands.length);
          for (const [x, y, z] of contacts) {
            assert.ok(Math.abs(x) < 0.5 && z > 0.56 && z < 1);
            assert.ok(y > heights[seat] + 0.0045 && y < heights[seat] + 0.007);
          }
        }
        seen.add(JSON.stringify(ids));
      }
  assert.equal(seen.size, 720);
});

test('an unknown, incomplete or duplicate cast never gets a substitute', () => {
  for (const value of ['../unsafe', '__proto__', 'constructor', '', null, undefined, cast.speaker]) {
    assert.throws(() => resolveCast({ ...cast, motion: value }));
  }
  assert.throws(() => resolveCast(null));
  assert.equal(rehearsalCast(new URLSearchParams(), cast), cast);
  for (const query of [
    'speaker=victoria-langley',
    'motion=..%2Funknown&speaker=harold-finch&opposition=florence-beckett',
    'motion=harold-finch&speaker=harold-finch&opposition=florence-beckett',
    'motion=harold-finch&speaker=victoria-langley&opposition=florence-beckett&motion=arthur-pennington',
  ])
    assert.throws(() => resolveCast(rehearsalCast(new URLSearchParams(query), cast)));
});

test('a rehearsal draws without replacement and the same link restores the cast', () => {
  const url = new URL('file:///index.html?motion=unknown#speaker');
  for (const fraction of [0, 0.42, 0.999999]) {
    const link = drawLink(url, () => fraction);
    assert.equal(link.hash, url.hash);
    assert.equal(url.search, '?motion=unknown');
    const result = resolveCast(rehearsalCast(link.searchParams, cast));
    assert.equal(new Set(Object.values(result)).size, 3);
    assert.deepEqual(resolveCast(rehearsalCast(new URL(link.href).searchParams, cast)), result);
  }
});

test('only the appointed models load, and delayed delivery cannot swap roles', async () => {
  const ids = resolveCast(cast);
  const pending = new Map();
  const actors = seatMembers(ids, (id) => new Promise((resolve) => pending.set(id, resolve)));
  assert.deepEqual([...pending.keys()], Object.values(ids));
  for (const id of [...pending.keys()].reverse()) pending.get(id)(await exportMember(models[id]));
  const seated = await actors;
  for (const seat of seats) {
    const actor = seated[seat];
    assert.equal(actor.name, cast[seat]);
    assert.ok(actor.scene.getObjectByName(cast[seat].replaceAll(' ', '_')));
    assert.deepEqual(actor.scene.position.toArray(), stations[seat].origin);
    assert.equal(actor.scene.rotation.y, stations[seat].yaw);
  }
});

test('a missing portrait cancels outstanding loads and preserves the original failure', async () => {
  const ids = resolveCast(cast);
  const cancelled = [];
  const actors = seatMembers(ids, async (id, signal) => {
    if (id === ids.opposition) throw new Error('missing model');
    return new Promise((_, reject) => {
      signal.addEventListener('abort', () => {
        cancelled.push(id);
        reject(signal.reason);
      });
    });
  });
  await assert.rejects(actors, /missing model/);
  assert.deepEqual(cancelled, [ids.motion, ids.speaker]);
});

test('a valid portrait delivered under the wrong name cannot take the floor', async () => {
  const ids = resolveCast(cast);
  const portrait = await exportMember(models[ids.speaker]);
  await assert.rejects(
    seatMembers(ids, async () => portrait),
    /Portrait does not match/,
  );
});

test('each close-up frames all ten heads and hand-held exhibits at maximum broadcast push', () => {
  const important = new Set(['head', 'handR', 'handL'].map((name) => joints.indexOf(name)));
  for (const id of memberIDs) {
    const { position, skinIndex } = models[id].create().geometry.attributes;
    const point = new Vector3();
    for (const seat of seats) {
      const shot = shots.find((shot) => shot.office === seat);
      const director = new CameraDirector(shot, () => {});
      const { origin, yaw } = stations[seat];
      const transform = new Matrix4().makeRotationY(yaw).setPosition(...origin);
      for (const aspect of [16 / 9, 390 / 844, 320 / 880]) {
        director.resize(aspect);
        director.present(shot, 0.96);
        const { camera } = director;
        camera.updateMatrixWorld();
        const projection = new Matrix4()
          .multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse)
          .multiply(transform);
        let maxX = 0,
          maxY = 0;
        for (let i = 0; i < position.count; i++) {
          if (!important.has(skinIndex.getX(i))) continue;
          point.fromBufferAttribute(position, i).applyMatrix4(projection);
          maxX = Math.max(maxX, Math.abs(point.x));
          maxY = Math.max(maxY, Math.abs(point.y));
        }
        assert.ok(maxX < 0.94 && maxY < 0.94, [id, seat, aspect, maxX, maxY].join(' '));
      }
    }
  }
});
