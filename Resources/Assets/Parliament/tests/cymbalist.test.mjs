import assert from 'node:assert/strict';
import test from 'node:test';
import { AnimationMixer, Box3, Group, Vector3 } from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { exportCymbalist } from '../tools/export.mjs';
import { minister, openHatch } from '../characters/minister';
import { upperLength, foreLength, wrist } from '../characters/cymbalist/rig';
import { openingAt, openingDuration } from '../direction/opening';
import { hatchDrive } from '../direction/hatch';
import { cabinetDrive, seatCymbalist } from '../direction/cabinet';

const binary = await exportCymbalist();
async function cast() {
  const { scene, animations } = await new GLTFLoader().parseAsync(binary.buffer, '');
  const robot = minister();
  seatCymbalist(robot, scene);
  robot.updateMatrixWorld(true);
  return { robot, scene, animations };
}

test('the exported cymbalist keeps both grips, makes two contacts and stays within the mount', async () => {
  const { robot, scene, animations } = await cast();
  const mount = scene.parent;
  assert.equal(mount.name, 'CymbalistMount');
  const { width, height, depth } = mount.userData.clearanceCentimetres;
  const allowed = new Box3(new Vector3(-width / 2, 0, -depth / 2), new Vector3(width / 2, height, depth / 2))
    .applyMatrix4(mount.matrixWorld)
    .expandByScalar(1e-6);
  const [clip] = animations;
  assert.equal(clip.name, 'CymbalClash');
  assert.ok(clip.validate());
  const mixer = new AnimationMixer(scene);
  const action = mixer.clipAction(clip).play();
  const left = scene.getObjectByName('LeftCymbal'),
    right = scene.getObjectByName('RightCymbal');
  const start = right.position.clone();
  assert.ok(start.x > 4);
  let contacts = 0,
    touching = false;
  for (let i = 0; i <= 144; i++) {
    mixer.setTime((i * clip.duration) / 144);
    robot.updateMatrixWorld(true);
    assert.ok(allowed.containsBox(new Box3().setFromObject(scene, true)), 'clearance at frame ' + i);
    const l = new Box3().setFromObject(left, true),
      r = new Box3().setFromObject(right, true);
    const gap = r.min.x - l.max.x;
    assert.ok(gap >= -1e-6, 'intersecting plates at frame ' + i);
    if (!touching && gap < 1e-6) contacts++;
    touching = gap < 1e-6;
    for (const side of ['Left', 'Right']) {
      const sleeve = scene.getObjectByName(side + 'Sleeve');
      const cuff = scene.getObjectByName(side + 'Cuff');
      const hand = scene.getObjectByName(side + 'Cymbal');
      const elbow = sleeve.localToWorld(new Vector3(0, upperLength, 0));
      const end = cuff.localToWorld(new Vector3(0, foreLength, 0));
      assert.ok(elbow.distanceTo(cuff.getWorldPosition(new Vector3())) < 0.0005);
      assert.ok(end.distanceTo(hand.localToWorld(new Vector3(wrist, 0, 0))) < 0.0005);
    }
  }
  assert.equal(contacts, 2);
  action.stop();
  assert.ok(right.position.equals(start));
});

test('opening plays one flourish, with manual replay and interruption on closing', async () => {
  const { robot, scene, animations } = await cast();
  const hatch = hatchDrive(robot, [openHatch()], () => {});
  const drive = cabinetDrive(hatch, scene, animations);
  const cymbal = scene.getObjectByName('RightCymbal');
  const start = cymbal.position.clone();
  assert.equal(scene.visible, false);
  drive.clash();
  assert.equal(drive.moving, false);
  drive.toggle();
  drive.update(0.7);
  assert.equal(drive.ready, false);
  drive.update(0.51);
  assert.equal(hatch.moving, false);
  assert.equal(scene.visible, true);
  assert.equal(drive.moving, true);
  drive.update(0.83);
  assert.ok(cymbal.position.x < 0.001);
  drive.clash();
  drive.update(2);
  assert.equal(drive.moving, false);
  assert.ok(cymbal.position.equals(start));
  assert.equal(drive.ready, true);
  drive.clash();
  drive.update(0.83);
  drive.toggle();
  drive.update(1.25);
  assert.equal(scene.visible, false);
  assert.equal(drive.ready, false);
  assert.equal(drive.moving, false);
  assert.ok(cymbal.position.equals(start));
});

test('reduced motion and camera changes settle the cabinet without an automatic strike', async () => {
  const { robot, scene, animations } = await cast();
  const drive = cabinetDrive(
    hatchDrive(robot, [openHatch()], () => {}),
    scene,
    animations,
  );
  drive.toggle();
  drive.finish();
  assert.equal(drive.ready, true);
  drive.clash();
  drive.update(0.83);
  assert.equal(drive.moving, true);
  drive.finish();
  assert.equal(drive.moving, false);
  assert.ok(scene.getObjectByName('RightCymbal').position.x > 4);
  assert.throws(() => seatCymbalist(new Group(), scene), /mount/);
  assert.throws(() => seatCymbalist(robot, scene), /already seated/);
});

test('a frame spanning the end of the hatch movement advances the cymbals by the remaining time', async () => {
  const { robot, scene, animations } = await cast();
  const opening = openHatch();
  const drive = cabinetDrive(
    hatchDrive(robot, [opening], () => {}),
    scene,
    animations,
  );
  drive.toggle();
  drive.update(opening.duration + 0.83);
  assert.ok(scene.getObjectByName('RightCymbal').position.x < 0.001);
  drive.update(animations[0].duration - 0.83 + 0.01);
  assert.equal(drive.ready, true);
});

test('only a fully closed hatch arms the next automatic performance', async () => {
  const { robot, scene, animations } = await cast();
  const drive = cabinetDrive(
    hatchDrive(robot, [openHatch()], () => {}),
    scene,
    animations,
  );
  drive.toggle();
  drive.update(1.25);
  drive.update(2.4);
  assert.equal(drive.ready, true);
  drive.toggle();
  drive.update(0.3);
  drive.toggle();
  drive.update(0.4);
  assert.equal(drive.ready, true);
  drive.toggle();
  drive.update(1.25);
  drive.toggle();
  drive.update(1.25);
  assert.equal(drive.moving, true);
  drive.update(0.78);
  assert.ok(scene.getObjectByName('RightCymbal').position.x < 0.001);
});

test('the opening samples both recorded hits, can rewind and restores the visitor’s controls', async () => {
  const { robot, scene, animations } = await cast();
  const drive = cabinetDrive(
    hatchDrive(robot, [openHatch()], () => {}),
    scene,
    animations,
  );
  const plate = scene.getObjectByName('RightCymbal');
  drive.toggle();
  drive.finish();
  for (const seconds of [9, 8.34]) {
    drive.present(openingAt(seconds).cabinetTime);
    assert.ok(plate.position.x < 0.001);
    drive.present(openingAt(7.58).cabinetTime);
    assert.ok(plate.position.x > 4);
  }
  for (const seconds of [9.5, openingDuration]) {
    drive.present(openingAt(seconds).cabinetTime);
    assert.ok(plate.position.x > 4);
  }
  drive.present(openingAt(8.34, true).cabinetTime);
  assert.equal(scene.visible, true);
  assert.ok(plate.position.x > 4);
  drive.present(openingAt(0).cabinetTime);
  assert.equal(scene.visible, false);
  drive.finish();
  assert.ok(drive.ready && scene.visible);
  drive.clash();
  drive.update(0.83);
  assert.ok(plate.position.x < 0.001);
});
