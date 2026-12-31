import {
  BoxGeometry,
  BufferGeometry,
  CatmullRomCurve3,
  CylinderGeometry,
  Float32BufferAttribute,
  Group,
  Mesh,
  MeshStandardMaterial,
  Quaternion,
  SphereGeometry,
  TubeGeometry,
  Vector3,
} from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import type { Point } from '../stage';

type Finish = MeshStandardMaterial;
const up = new Vector3(0, 1, 0);

// The drawings use centimetres and a common origin. Only the rigid assemblies
// have pivots. One mesh per finish keeps the screw heads and trim inexpensive.
export class Assembly<Palette> {
  private readonly batches = new Map<Finish, BufferGeometry[]>();
  constructor(readonly m: Palette) {}

  add(material: Finish, geometry: BufferGeometry) {
    geometry.deleteAttribute('uv');
    if (!geometry.index)
      geometry.setIndex(Array.from({ length: geometry.attributes.position.count }, (_, i) => i));
    const batch = this.batches.get(material) ?? [];
    batch.push(geometry);
    this.batches.set(material, batch);
  }

  box(m: Finish, at: Point, size: Point, bevel = 0, tilt = 0) {
    const g = bevel ? new RoundedBoxGeometry(...size, 2, bevel) : new BoxGeometry(...size);
    this.add(m, g.rotateZ(tilt).translate(...at));
  }

  oval(m: Finish, at: Point, radii: Point, tilt = 0) {
    const n = Math.max(...radii) > 2 ? 32 : 14;
    this.add(
      m,
      new SphereGeometry(1, n, n / 2)
        .scale(...radii)
        .rotateZ(tilt)
        .translate(...at),
    );
  }

  shaft(m: Finish, a: Point, b: Point, r: number, endRadius = r) {
    const start = new Vector3(...a),
      axis = new Vector3(...b).sub(start);
    const mid = start.addScaledVector(axis, 0.5);
    const g = new CylinderGeometry(endRadius, r, axis.length(), r > 1 ? 40 : 16);
    this.add(
      m,
      g.applyQuaternion(new Quaternion().setFromUnitVectors(up, axis.normalize())).translate(mid.x, mid.y, mid.z),
    );
  }

  pipe(m: Finish, r: number, points: Point[], closed = false) {
    const path = new CatmullRomCurve3(
      points.map((p) => new Vector3(...p)),
      closed,
    );
    this.add(m, new TubeGeometry(path, Math.max(12, points.length * 2), r, 8, closed));
  }

  // Sample two-dimensional sections rather than stretching a sphere. This
  // gives the brow, breastplate and shoulder armour their own silhouettes.
  surface(m: Finish, n: number, rows: number, point: (u: number, v: number) => Point) {
    const vertices: number[] = [],
      indices: number[] = [];
    for (let j = 0; j <= rows; j++)
      for (let i = 0; i <= n; i++) {
        vertices.push(...point(i / n, j / rows));
        if (i < n && j < rows) {
          const a = j * (n + 1) + i,
            b = a + n + 1;
          indices.push(a, a + 1, b, b, a + 1, b + 1);
        }
      }
    const g = new BufferGeometry();
    g.setAttribute('position', new Float32BufferAttribute(vertices, 3));
    g.setIndex(indices);
    g.computeVertexNormals();
    this.add(m, g);
  }

  finish(name: string, pivot: Point = [0, 0, 0]) {
    const group = new Group();
    group.name = name;
    group.position.set(...pivot);
    for (const [material, pieces] of this.batches) {
      const g = mergeGeometries(pieces);
      g.translate(-pivot[0], -pivot[1], -pivot[2]);
      const mesh = new Mesh(g, material);
      mesh.name = name + '_' + material.name.replaceAll(' ', '_');
      group.add(mesh);
    }
    return group;
  }
}

export const sides = [-1, 1] as const;
export function samples(n: number, f: (t: number) => Point) {
  return Array.from({ length: n + 1 }, (_, i) => f(i / n));
}

// Uniform cubic interpolation for measured cross sections, including the ends.
export function section(rows: number[][], t: number) {
  const x = t * (rows.length - 1),
    i = Math.min(Math.floor(x), rows.length - 2),
    u = x - i;
  return rows[i].map((b, k) => {
    const a = rows[Math.max(0, i - 1)][k],
      c = rows[i + 1][k],
      d = rows[Math.min(i + 2, rows.length - 1)][k];
    return b + 0.5 * u * (c - a + u * (2 * a - 5 * b + 4 * c - d + u * (3 * (b - c) + d - a)));
  });
}

// Shell sections give height, half width, half depth and depth offset.
export function shell<Palette>(part: Assembly<Palette>, m: Finish, rows: number[][]) {
  part.surface(m, 56, rows.length * 4, (u, v) => {
    const [y, w, d, z] = section(rows, v);
    return [w * Math.sin(2 * Math.PI * u), y, z + d * Math.cos(2 * Math.PI * u)];
  });
}
