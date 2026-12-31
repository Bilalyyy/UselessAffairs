import {
  BoxGeometry,
  CylinderGeometry,
  Euler,
  Group,
  InstancedMesh,
  Matrix4,
  Mesh,
  Quaternion,
  SphereGeometry,
  Vector3,
  type BufferGeometry,
  type Material,
  type Object3D,
} from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import type { Point } from '../stage';
import type { Finishes } from './materials';

const solid = new BoxGeometry();
const cushion = new RoundedBoxGeometry(1, 1, 1, 1, 0.105);
const spindle = new CylinderGeometry(1, 1, 1, 12);
const globe = new SphereGeometry(1, 16, 10);
const bead = new SphereGeometry(1, 8, 5);
const unit: Point = [1, 1, 1];

interface Batch {
  geometry: BufferGeometry;
  material: Material;
  transforms: Matrix4[];
}

// Batch repeated parts by geometry and finish. Only static scenery goes through
// this builder. Actors, props and lights can move independently of the batches.
export class Workshop {
  readonly root = new Group();
  private frame = new Matrix4();
  private batches = new Map<string, Batch>();
  constructor(readonly m: Finishes) {}

  at(origin: Point, yaw: number, assemble: () => void) {
    const parent = this.frame;
    this.frame = parent.clone().multiply(new Matrix4().makeRotationY(yaw).setPosition(...origin));
    try {
      assemble();
    } finally {
      this.frame = parent;
    }
  }

  // Position independent props and lights in the same local frame as the scenery.
  place(object: Object3D, point: Point, yaw = 0) {
    object.position.set(...point);
    object.rotation.y = yaw;
    object.applyMatrix4(this.frame);
    this.root.add(object);
  }

  part(g: BufferGeometry, material: Material, point: Point, size: Point = unit, rotation: Point = [0, 0, 0]) {
    const key = g.uuid + material.uuid;
    let batch = this.batches.get(key);
    if (!batch) {
      batch = { geometry: g, material, transforms: [] };
      this.batches.set(key, batch);
    }
    const orientation = new Quaternion().setFromEuler(new Euler(...rotation));
    const matrix = new Matrix4().compose(new Vector3(...point), orientation, new Vector3(...size));
    batch.transforms.push(matrix.premultiply(this.frame));
  }

  box(material: Material, at: Point, size: Point, tilt = 0) {
    this.part(solid, material, at, size, [0, 0, tilt]);
  }

  pad(material: Material, at: Point, size: Point, lean = 0) {
    this.part(cushion, material, at, size, [lean, 0, 0]);
  }

  post(material: Material, at: Point, radius: number, height: number) {
    this.part(spindle, material, at, [radius, height, radius]);
  }

  ball(material: Material, at: Point, r: number, h = r, d = r) {
    this.part(r < 0.052 ? bead : globe, material, at, [r, h, d]);
  }

  finish() {
    for (const { geometry, material, transforms } of this.batches.values()) {
      const mesh =
        transforms.length === 1
          ? new Mesh(geometry, material)
          : new InstancedMesh(geometry, material, transforms.length);
      if (mesh instanceof InstancedMesh) transforms.forEach((matrix, i) => mesh.setMatrixAt(i, matrix));
      else mesh.applyMatrix4(transforms[0]);
      mesh.castShadow = material !== this.m.glass && material !== this.m.sky && !material.transparent;
      mesh.receiveShadow = true;
      this.root.add(mesh);
    }
    this.batches.clear();
    return this.root;
  }
}
