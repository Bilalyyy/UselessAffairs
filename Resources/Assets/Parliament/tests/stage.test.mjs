import assert from 'node:assert/strict';
import test from 'node:test';
import { PerspectiveCamera, Vector3, BoxGeometry, MeshBasicMaterial } from 'three';
import { gavel } from '../environment/gavel';
import { stations, dais } from '../stage';
import { cabinetView, shots } from '../direction/views';
import { CameraDirector, verticalFov } from '../direction/camera';
import { Workshop } from '../environment/workshop';

test('every station has a view and opposing desks face one another', () => {
  assert.equal(shots.length, 1 + Object.keys(stations).length);
  assert.equal(stations.motion.origin[0], -stations.opposition.origin[0]);
  assert.equal(stations.motion.yaw, -stations.opposition.yaw);
  for (const { origin, yaw } of Object.values(stations)) {
    const forward = new Vector3(Math.sin(yaw), 0, Math.cos(yaw));
    assert.ok(forward.dot(new Vector3(...origin)) < 0);
    assert.ok(shots.some((s) => s.focus[0] === origin[0] && s.focus[2] === origin[2]));
  }
  assert.equal(stations.speaker.origin[1], dais);
});

test('the wide shot frames all four positions and the crest in landscape', () => {
  const shot = shots[0];
  const camera = new PerspectiveCamera(shot.fov, 16 / 9, 0.05, 40);
  camera.position.set(...shot.eye);
  camera.lookAt(...shot.focus);
  camera.updateMatrixWorld();
  const heads = Object.values(stations).map(({ origin: [x, y, z] }) => [x, y + 1.4, z]);
  for (const point of [...heads, [0, 6.4, -7]]) {
    const { x, y, z } = new Vector3(...point).project(camera);
    assert.ok(Math.abs(x) < 0.95 && Math.abs(y) < 0.95 && Math.abs(z) < 1);
  }
  assert.ok(verticalFov(shot.fov, 390 / 844) > shot.fov);
  assert.ok(verticalFov(shot.fov, 0.15) <= 74);
});

test('repeated parts batch together and local placements do not affect adjacent furniture', () => {
  const w = new Workshop({});
  const geometry = new BoxGeometry();
  const material = new MeshBasicMaterial();
  w.at([2, 0, 0], Math.PI / 2, () => {
    w.at([0, 0, 1], 0, () => w.part(geometry, material, [0, 0, 0]));
  });
  w.part(geometry, material, [0, 0, 0]);
  const group = w.finish();
  assert.equal(group.children.length, 1);
  assert.equal(group.children[0].count, 2);
  group.children[0].computeBoundingBox();
  const center = group.children[0].boundingBox.getCenter(new Vector3());
  assert.ok(center.distanceTo(new Vector3(1.5, 0, 0)) < 0.00001);
});

test('the gavel follows its desk placement and can move independently afterwards', () => {
  const finishes = {
    walnut: new MeshBasicMaterial(),
    brass: new MeshBasicMaterial(),
    dark: new MeshBasicMaterial(),
  };
  const w = new Workshop(finishes);
  const prop = gavel(finishes);
  w.at([2, 1, 0], Math.PI / 2, () => {
    w.at([0, 0, 1], 0, () => {
      w.post(finishes.dark, [0, 0, 0], 0.15, 0.08);
      w.place(prop, [0, 0.04, 0]);
    });
  });
  const group = w.finish();
  assert.equal(group.getObjectByName('gavel'), prop);
  assert.ok(prop.position.distanceTo(new Vector3(3, 1.04, 0)) < 1e-9);
  prop.position.y += 0.3;
  const block = group.children.find((child) => child !== prop);
  assert.ok(block.position.distanceTo(new Vector3(3, 1, 0)) < 1e-9);
});

function cameraFixture(t) {
  let tick;
  globalThis.requestAnimationFrame = (fn) => {
    tick = fn;
    return 0; // A frame handle can be zero.
  };
  globalThis.cancelAnimationFrame = () => {
    tick = undefined;
  };
  t.after(() => {
    delete globalThis.requestAnimationFrame;
    delete globalThis.cancelAnimationFrame;
  });
  const director = new CameraDirector(shots[0], () => {});
  director.resize(16 / 9);
  return {
    director,
    camera: director.camera,
    advance: (ms) => tick(performance.now() + ms),
    pending: () => tick !== undefined,
  };
}

test('the dolly keeps the cymbalist in view in both directions', (t) => {
  const { director, camera, advance } = cameraFixture(t);
  const portrait = shots.find((shot) => shot.office === 'minister');
  director.present(portrait, 1);
  for (const shot of [cabinetView, portrait]) {
    director.moveTo(shot, true, 'dolly');
    for (const ms of [150, 450, 750, 950]) {
      advance(ms);
      camera.updateMatrixWorld();
      for (const y of [1.2, 1.49]) {
        const point = new Vector3(0, y, stations.minister.origin[2] - 0.14).project(camera);
        assert.ok(Math.abs(point.y) < 1);
      }
    }
  }
});

test('manual adjustments during a transition do not teleport the camera', (t) => {
  const { director, camera, advance } = cameraFixture(t);
  director.moveTo(shots[1], true);
  advance(400);
  const position = camera.position.clone();
  const facing = camera.quaternion.clone();
  director.adjust(0.02, 0);
  assert.ok(camera.position.distanceTo(position) < 1e-9);
  assert.ok(Math.abs(camera.quaternion.angleTo(facing) - 0.02) < 1e-6);
  advance(1000);
  assert.ok(camera.position.distanceTo(new Vector3(...shots[1].eye)) < 1e-9);
});

test('reframing a zoomed view remains continuous across successive transitions', (t) => {
  const { director, camera, advance } = cameraFixture(t);
  director.adjust(0, 0, 0.6);
  director.moveTo(shots[1], true);
  advance(400);
  const fov = camera.fov;
  director.adjust(0.01, 0);
  assert.equal(camera.fov, fov);
  director.moveTo(shots[2], true);
  assert.equal(camera.fov, fov);
  advance(1000);
  assert.equal(camera.fov, shots[2].fov);
});

test('screen rotation preserves manual framing relative to the new aspect ratio', (t) => {
  const { director, camera } = cameraFixture(t);
  director.adjust(0.4, 0.1, 0.75);
  const facing = camera.quaternion.clone();
  director.resize(390 / 844);
  assert.ok(camera.quaternion.angleTo(facing) < 1e-6);
  assert.equal(camera.fov, verticalFov(shots[0].fov, 390 / 844) * 0.75);
});

test('camera cuts stop outstanding transitions and reset manual framing', (t) => {
  const { director, advance, pending } = cameraFixture(t);
  director.moveTo(shots[1], true);
  assert.equal(director.moving, true);
  advance(450);
  assert.ok(director.camera.position.y > shots[0].eye[1]);
  director.moveTo(shots[2], false);
  assert.equal(pending(), false);
  assert.equal(director.moving, false);
  assert.ok(director.camera.position.distanceTo(new Vector3(...shots[2].eye)) < 1e-9);
  director.adjust(0.4, 0.1, 0.75);
  assert.ok(director.camera.fov < shots[2].fov);
  director.moveTo(shots[0], true);
  advance(1000);
  assert.equal(director.moving, false);
  assert.ok(director.camera.position.distanceTo(new Vector3(...shots[0].eye)) < 1e-9);
  assert.equal(director.camera.fov, shots[0].fov);
});

test('a broadcast takes over a moving camera and reproduces a shot after seeking', (t) => {
  const { director, camera, advance, pending } = cameraFixture(t);
  director.moveTo(shots[1], true);
  advance(200);
  director.present(shots[3], 0.98);
  assert.equal(pending(), false);
  const facing = camera.quaternion.clone();
  director.present(shots[0], 1);
  director.present(shots[3], 0.98);
  assert.ok(camera.quaternion.angleTo(facing) < 1e-6);
  assert.deepEqual(camera.position.toArray(), shots[3].eye);
  assert.equal(camera.fov, shots[3].fov * 0.98);
});
