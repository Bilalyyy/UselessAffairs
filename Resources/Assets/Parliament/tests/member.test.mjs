import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { AnimationMixer, CatmullRomCurve3, LoopOnce, Vector3 } from 'three';
import { Sculpt } from '../characters/sculpt';
import { exportMember, models } from '../tools/export.mjs';
import { memberIDs, roster, portraitID } from '../preview/roster';
import { performer } from '../preview/performer';
import { stations } from '../stage';
import { joints } from '../characters/rig';
import { whitmore } from '../characters/whitmore';
import { seatedClips } from '../animation/seated';

test('every member eligible for the draw has a unique portrait and profile', () => {
  const swiftSource = readFileSync(
    '../../../Sources/UselessAffairs/Features/ParliamentaryProceedings/Application/Parliamentarian.swift',
    'utf8',
  );
  const names = Array.from(swiftSource.matchAll(/^\s*case\s+\w+\s*=\s*"([^"]+)"/gm), ([, name]) =>
    name.toLowerCase().replaceAll(' ', '-'),
  );
  assert.ok(names.length > 0);
  assert.deepEqual([...memberIDs].sort(), names.sort());
  for (const id of memberIDs) {
    assert.equal(roster[id].name.toLowerCase().replaceAll(' ', '-'), id);
    assert.equal(portraitID('#' + id), id);
  }
  assert.deepEqual(Object.keys(models).sort(), names.sort());
  assert.equal(new Set(Object.values(models).map((model) => model.create)).size, names.length);
});

test('portrait links resolve only registered members, even when opened from disk', () => {
  for (const hash of ['', '#../gallery', '#constructor', '#__proto__', '#%2e%2e/script', '#not-a-member']) {
    assert.equal(portraitID(hash), 'arthur-pennington');
  }
});

function checkPose(scene, clip, time) {
  for (const track of clip.tracks) {
    const joint = scene.getObjectByName(track.name.split('.')[0]);
    const expected = track.createInterpolant().evaluate(time);
    joint.quaternion
      .toArray()
      .forEach((value, i) => assert.ok(Math.abs(value - expected[i]) < 1e-5, track.name));
  }
}

for (const [name, model] of Object.entries(models)) {
  const { create, profile } = model;
  const { listening, speaking, indignation } = seatedClips(profile);
  test(name + ' has finite geometry, unit normals and normalized joint weights', () => {
    const member = create();
    assert.equal(member.name.toLowerCase().replaceAll('_', '-'), name);
    const { position, normal, color, skinWeight, skinIndex } = member.geometry.attributes;
    assert.deepEqual(
      member.skeleton.bones.map((b) => b.name),
      joints,
    );
    assert.equal(new Set(joints).size, joints.length);
    for (const attribute of [position, normal, color, skinWeight, skinIndex]) {
      assert.equal(attribute.count, position.count);
      assert.ok(attribute.array.every(Number.isFinite));
    }
    const n = new Vector3();
    for (let i = 0; i < position.count; i++) {
      assert.ok(Math.abs(n.fromBufferAttribute(normal, i).length() - 1) < 0.0005);
      let total = 0;
      for (let slot = 0; slot < 4; slot++) {
        const weight = skinWeight.getComponent(i, slot);
        assert.ok(weight >= 0 && weight <= 1);
        assert.ok(skinIndex.getComponent(i, slot) < joints.length);
        total += weight;
      }
      assert.ok(Math.abs(total - 1) < 1e-6);
    }
    assert.ok(member.geometry.index.array.every((i) => i < position.count));
    assert.equal(
      member.geometry.groups.reduce((sum, g) => sum + g.count, 0),
      member.geometry.index.count,
    );
    assert.ok(position.count < 65536, 'stay within 16-bit vertex indices');
  });

  test(name + ' can speak and blink independently on the common seated rig', () => {
    const member = create();
    const other = whitmore();
    for (const bone of member.skeleton.bones) {
      const reference = other.skeleton.getBoneByName(bone.name);
      assert.notEqual(bone, reference);
      assert.deepEqual(bone.position, reference.position);
      if (bone.parent.isBone) assert.equal(bone.parent.name, reference.parent.name);
    }
    const mixer = new AnimationMixer(member);
    const pitch = (name) => member.skeleton.getBoneByName(name).rotation.x;
    for (const clip of [listening, speaking, indignation]) {
      assert.ok(clip.validate());
      for (const track of clip.tracks) assert.ok(joints.includes(track.name.split('.')[0]));
    }
    mixer.clipAction(listening).play();
    mixer.update(1.92);
    const speech = mixer.clipAction(speaking).setLoop(LoopOnce, 1).play();
    mixer.update(0.28);
    assert.ok(pitch('jaw') > 0.1);
    assert.ok(pitch('eyelidL') > 0.4);
    assert.equal(pitch('eyelidL'), pitch('eyelidR'));
    assert.ok(other.skeleton.getBoneByName('jaw').rotation.x === 0);
    mixer.update(3.4);
    assert.equal(speech.isRunning(), false);
    assert.ok(Math.abs(pitch('jaw')) < 1e-6);
    assert.ok(pitch('eyelidR') > 0.3);
    mixer.update(6.4);
    assert.ok(Math.abs(pitch('eyelidR')) < 1e-6);
    assert.ok(Math.abs(member.skeleton.getBoneByName('neck').rotation.y) < 1e-6);
  });

  test(name + ' plays its profile after GLB export and placement at an arbitrary desk', async () => {
    const bytes = await exportMember(model);
    // The asset may be a view into a larger binary bundle.
    const packed = new Uint8Array(bytes.length + 8);
    packed.set(bytes, 4);
    const { scene, listen, play, busy, mixer } = await performer(packed.subarray(4, -4), stations.opposition);
    assert.deepEqual(scene.position.toArray(), stations.opposition.origin);
    assert.equal(scene.rotation.y, stations.opposition.yaw);
    const meshes = [];
    scene.traverse((node) => {
      if (node.isSkinnedMesh) meshes.push(node);
    });
    assert.ok(meshes.length > 0);
    for (const mesh of meshes) {
      assert.deepEqual(
        mesh.skeleton.bones.map((b) => b.name),
        joints,
      );
      assert.ok(mesh.geometry.attributes.color.array.every(Number.isFinite));
    }
    listen.play();
    play('speaking');
    play('indignation');
    mixer.update(0.28);
    assert.equal(busy(), true);
    checkPose(scene, speaking, 0.28);
    mixer.update(3.5);
    assert.equal(busy(), false);
    assert.ok(Math.abs(scene.getObjectByName('jaw').rotation.x) < 1e-6);
    checkPose(scene, listening, listen.time);
    for (let repeat = 0; repeat < 2; repeat++) {
      play('indignation');
      play('speaking');
      mixer.update(0.58);
      assert.equal(busy(), true);
      checkPose(scene, indignation, 0.58);
      checkPose(scene, listening, listen.time);
      assert.ok(Math.abs(scene.getObjectByName('jaw').rotation.x) < 1e-6);
      mixer.update(indignation.duration - 0.58 + 0.01);
      assert.equal(busy(), false);
      checkPose(scene, indignation, 0);
    }

    // Changing seats must cancel both layers, even halfway through a gesture.
    play('indignation');
    mixer.update(0.58);
    mixer.stopAllAction();
    assert.equal(busy(), false);
    checkPose(scene, listening, 0);
    checkPose(scene, indignation, 0);
    play('speaking');
    mixer.update(0.28);
    checkPose(scene, speaking, 0.28);
    checkPose(scene, listening, 0);
  });

  test(name + ' keeps the resting hand near the blotter and the exhibit above the desk', () => {
    const member = create();
    const mixer = new AnimationMixer(member);
    mixer.clipAction(listening).play();
    mixer.clipAction(indignation).setLoop(LoopOnce, 1).play();
    const { skinIndex } = member.geometry.attributes;
    const hands = ['handL', 'handR'].map((name) => {
      const vertices = [];
      for (let i = 0; i < skinIndex.count; i++) {
        if (skinIndex.getX(i) === joints.indexOf(name)) vertices.push(i);
      }
      return vertices;
    });
    const p = new Vector3();
    const speaker = create === whitmore;
    const deskHeight = speaker ? 1.0145 : 0.9185;
    const rightHandHeights = [];
    const sampleTimes = [
      0,
      0.28,
      1.8,
      2.2,
      4,
      5.9,
      9.7,
      12,
      ...indignation.tracks.flatMap((track) => Array.from(track.times)),
    ];
    for (const time of sampleTimes.sort((a, b) => a - b)) {
      mixer.update(time - mixer.time);
      member.updateMatrixWorld(true);
      for (const [index, hand] of hands.entries()) {
        let lowest = Infinity;
        for (const vertex of hand) {
          member.getVertexPosition(vertex, p);
          if (p.z > 0.55) lowest = Math.min(p.y, lowest);
        }
        assert.ok(Number.isFinite(lowest) && lowest >= deskHeight);
        if (index === 1) rightHandHeights.push(lowest);
        if (speaker || index === 0) assert.ok(lowest < deskHeight + 0.023);
      }
    }
    if (name === 'victoria-langley')
      assert.ok(rightHandHeights[0] < deskHeight + 0.005, 'the seal must reach the desk');
    if (profile?.indignation?.forearmR || profile?.indignation?.handR) {
      assert.ok(Math.max(...rightHandHeights) - rightHandHeights[0] > 0.015, 'lift the exhibit');
      assert.ok(Math.abs(rightHandHeights.at(-1) - rightHandHeights[0]) < 1e-6, 'lower the exhibit');
    }
  });
}

test('swept sections stay perpendicular to the path across uneven control points', () => {
  const sculpt = new Sculpt();
  const path = [
    [0, 0, 0, 1],
    [0, 1, 0, 1],
    [9, 8, 0, 1],
    [10, 8, 1, 1],
  ];
  const curve = new CatmullRomCurve3(path.map(([x, y, z]) => new Vector3(x, y, z)));
  const sides = 8;
  sculpt.stroke('head', 0xffffff, path, 'matte', sides);
  const { geometry, material } = sculpt.finish();
  assert.equal(geometry.groups.length, 1);
  assert.equal(material.length, 1);
  const { position } = geometry.attributes;
  const rows = position.count / sides;
  for (let i = 0; i < rows; i++) {
    const centre = curve.getPointAt(i / (rows - 1));
    const tangent = curve.getTangentAt(i / (rows - 1));
    for (let j = 0; j < sides; j++) {
      const radial = new Vector3()
        .fromBufferAttribute(position, i * sides + j)
        .multiplyScalar(100)
        .sub(centre);
      assert.ok(Math.abs(radial.length() - 1) < 1e-5);
      assert.ok(Math.abs(radial.dot(tangent)) < 1e-5);
    }
  }
});
