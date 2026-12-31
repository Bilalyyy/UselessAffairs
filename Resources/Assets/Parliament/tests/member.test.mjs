import assert from 'node:assert/strict';
import test from 'node:test';
import { AnimationMixer, CatmullRomCurve3, LoopOnce, Vector3 } from 'three';
import { Sculpt } from '../characters/sculpt';
import { exportWhitmore } from '../tools/export.mjs';
import { performer } from '../preview/performer';
import { stations } from '../stage';
import { joints } from '../characters/rig';
import { whitmore } from '../characters/whitmore';
import { listening, speaking } from '../animation/seated';

test('seated member has finite geometry, unit normals and normalized joint weights', () => {
  const member = whitmore();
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

test('seated motion binds by joint name and speech can finish without cancelling a blink', () => {
  const member = whitmore();
  const other = whitmore();
  const mixer = new AnimationMixer(member);
  const pitch = (name) => member.skeleton.getBoneByName(name).rotation.x;
  for (const clip of [listening, speaking]) {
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

test('both hands remain within reach of the Speaker’s blotter during listening and speech', () => {
  const member = whitmore();
  const mixer = new AnimationMixer(member);
  mixer.clipAction(listening).play();
  mixer.clipAction(speaking).play();
  const { skinIndex } = member.geometry.attributes;
  const hands = ['handL', 'handR'].map((name) => {
    const vertices = [];
    for (let i = 0; i < skinIndex.count; i++) {
      if (skinIndex.getX(i) === joints.indexOf(name)) vertices.push(i);
    }
    return vertices;
  });
  const p = new Vector3();
  const deskHeight = 1.0145;
  for (const time of [0, 0.28, 1.8, 2.2, 4, 5.9, 9.7, 12]) {
    mixer.setTime(time);
    member.updateMatrixWorld(true);
    for (const hand of hands) {
      let lowest = Infinity;
      for (const index of hand) {
        member.getVertexPosition(index, p);
        if (p.z > 0.55) lowest = Math.min(p.y, lowest);
      }
      assert.ok(lowest >= deskHeight && lowest < deskHeight + 0.012);
    }
  }
});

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

test('the gallery can load the exported GLB, place the member and play both clips', async () => {
  const bytes = await exportWhitmore();
  // The asset may be a view into a larger binary bundle.
  const packed = new Uint8Array(bytes.length + 8);
  packed.set(bytes, 4);
  const { scene, listen, speak, mixer } = await performer(packed.subarray(4, -4), stations.speaker);
  assert.deepEqual(scene.position.toArray(), stations.speaker.origin);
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
  speak.play();
  mixer.update(0.28);
  assert.ok(scene.getObjectByName('jaw').rotation.x > 0.1);
  mixer.update(3.5);
  assert.equal(speak.isRunning(), false);
  assert.ok(Math.abs(scene.getObjectByName('jaw').rotation.x) < 1e-6);
  assert.ok(scene.getObjectByName('neck').rotation.y < -0.2);
});
