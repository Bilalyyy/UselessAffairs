import assert from 'node:assert/strict';
import test from 'node:test';
import { Box3, Raycaster, Triangle, Vector3 } from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { minister } from '../characters/minister';
import { compartment, hinges } from '../characters/minister/hatch';
import { exportMinister } from '../tools/export.mjs';
import { CameraDirector } from '../direction/camera';
import { shots, cabinetView } from '../direction/views';
import { hatchDrive } from '../direction/hatch';
import { stations } from '../stage';

test('the Minister stands on the floor with five fingertips per hand at the lectern', () => {
  const model = minister();
  model.updateMatrixWorld(true);
  assert.ok(Math.abs(new Box3().setFromObject(model).min.y) < 1e-6);
  const tips = [[], []];
  const p = new Vector3();
  model.traverse((mesh) => {
    if (!mesh.isMesh) return;
    const { position, normal } = mesh.geometry.attributes;
    assert.ok(position.array.every(Number.isFinite));
    for (let i = 0; i < position.count; i++) {
      assert.ok(Math.abs(p.fromBufferAttribute(normal, i).length() - 1) < 1e-4, mesh.name);
      p.fromBufferAttribute(position, i).applyMatrix4(mesh.matrixWorld);
      if (p.z < 0.41) continue;
      assert.ok(p.y >= 1.0785, mesh.name);
      if (p.y < 1.08) tips[Number(p.x > 0)].push(p.x);
    }
  });
  for (const hand of tips) {
    hand.sort((a, b) => a - b);
    const contacts = hand.filter((x, i) => !i || x - hand[i - 1] > 0.01);
    assert.equal(contacts.length, 5);
  }
});

function checkClearance(object, box) {
  const triangle = new Triangle();
  const points = [triangle.a, triangle.b, triangle.c];
  object.traverse((mesh) => {
    if (!mesh.isMesh) return;
    const {
      index,
      attributes: { position },
    } = mesh.geometry;
    for (let i = 0; i < index.count; i += 3) {
      for (let j = 0; j < 3; j++)
        points[j].fromBufferAttribute(position, index.getX(i + j)).applyMatrix4(mesh.matrixWorld);
      assert.ok(!box.intersectsTriangle(triangle), mesh.name + ' enters the reserved space');
    }
  });
}

test('the exported hatch clears the cymbalist and exposes the seat before closing again', async () => {
  const bytes = await exportMinister();
  const { scene, animations } = await new GLTFLoader().parseAsync(bytes.buffer, '');
  const root = scene.getObjectByName('Minister');
  const mount = scene.getObjectByName('CymbalistMount');
  assert.equal(mount.parent, root);
  assert.deepEqual(mount.position.toArray(), compartment.floor);
  assert.equal(animations.length, 1);
  const [clip] = animations;
  assert.equal(clip.name, 'OpenHatch');
  assert.ok(clip.validate());
  let light = 0;
  const drive = hatchDrive(scene, animations, (value) => {
    light = value;
  });
  const doors = hinges.map((name) => scene.getObjectByName(name));
  const { width, height, depth } = compartment;
  assert.deepEqual(mount.userData.clearanceCentimetres, { width, height, depth });
  assert.ok(mount.getWorldPosition(new Vector3()).distanceTo(new Vector3(0, 1.2, 0.04)) < 1e-6);
  scene.updateMatrixWorld(true);
  const box = new Box3(new Vector3(-width / 2, 0, -depth / 2), new Vector3(width / 2, height, depth / 2))
    .applyMatrix4(mount.matrixWorld)
    .expandByScalar(-1e-6);
  checkClearance(scene, box);
  function advance(seconds) {
    drive.update(seconds);
    scene.updateMatrixWorld(true);
  }
  function firstHit(x) {
    return new Raycaster(new Vector3(x, 1.36, 1), new Vector3(0, 0, -1)).intersectObject(root)[0].object.parent
      .name;
  }
  drive.toggle();
  for (let i = 1; i <= 12; i++) {
    advance(i === 12 ? clip.duration : clip.duration / 12);
    for (const door of doors) checkClearance(door, box);
    assert.ok(Math.abs(doors[0].quaternion.y + doors[1].quaternion.y) < 1e-6);
  }
  assert.equal(drive.moving, false);
  assert.equal(light, 1);
  assert.ok(doors[1].quaternion.y > Math.SQRT1_2);
  for (const x of [-0.07, 0.07]) assert.equal(firstHit(x), 'Cabinet');
  const open = doors[0].quaternion.clone();
  drive.toggle();
  advance(clip.duration / 2);
  const middle = doors[0].quaternion.clone();
  drive.toggle();
  assert.ok(doors[0].quaternion.equals(middle));
  advance(clip.duration / 2);
  assert.ok(doors[0].quaternion.equals(open));
  drive.toggle();
  advance(clip.duration / 3);
  assert.equal(drive.moving, true);
  assert.equal(drive.targetOpen, false);
  drive.finish();
  scene.updateMatrixWorld(true);
  assert.equal(light, 0);
  assert.equal(drive.moving, false);
  assert.equal(firstHit(-0.07), hinges[0]);
  assert.equal(firstHit(0.07), hinges[1]);
  drive.toggle();
  assert.equal(drive.targetOpen, true);
  drive.finish();
  assert.equal(drive.moving, false);
  assert.equal(light, 1);
  assert.ok(doors[0].quaternion.equals(open));
  assert.equal(clip.tracks.length, 2);
});

test('the Minister portrait keeps the hands and open doors in frame on desktop and mobile', () => {
  const front = shots.find((shot) => shot.office === 'minister');
  for (const [shot, width, depth] of [
    [front, 0.53, 0.67],
    [cabinetView, 0.28, 0.35],
  ]) {
    const director = new CameraDirector(shot, () => {});
    for (const aspect of [16 / 9, 390 / 844]) {
      director.resize(aspect);
      director.camera.updateMatrixWorld();
      for (const side of [-1, 1]) {
        const point = new Vector3(width * side, shot.focus[1], stations.minister.origin[2] - depth).project(
          director.camera,
        );
        assert.ok(Math.abs(point.x) < 0.98);
      }
    }
  }
});
