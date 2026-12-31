import {
  BufferGeometry,
  CatmullRomCurve3,
  Color,
  DoubleSide,
  Euler,
  Quaternion,
  Float32BufferAttribute,
  MeshStandardMaterial,
  SkinnedMesh,
  SphereGeometry,
  Uint16BufferAttribute,
  Vector3,
} from 'three';
import { joints, seatedSkeleton, type Joint } from './rig';
import type { Point } from '../stage';

type Finish = 'check' | 'matte' | 'metal' | 'polished';
type Tint = number | Color;
export type Paint = Tint | ((u: number, v: number, p: Vector3) => Tint);
type RadiusPoint = [x: number, y: number, z: number, radius: number];
type ProfileRow = [height: number, widthRadius: number, depthRadius: number, centreZ: number];
type Binding = Joint | [Joint, Joint, (p: Vector3) => number];
const index = (joint: Joint) => joints.indexOf(joint);
const finishes = {
  matte: { roughness: 0.77 },
  check: { roughness: 0.91 },
  metal: { roughness: 0.26, metalness: 0.78 },
  polished: { roughness: 0.26 },
};

export function profile(rows: ProfileRow[]) {
  // A stack of elliptical sections, each defined by height, width and depth
  // radii, and its forward offset. Interpolate the two radii independently.
  const outline = new CatmullRomCurve3(rows.map(([y, x, z]) => new Vector3(x, y, z)));
  const centres = new CatmullRomCurve3(rows.map(([y, , , z]) => new Vector3(0, y, z)));
  return (u: number, v: number) => {
    const angle = u * 2 * Math.PI;
    const { x, y, z } = outline.getPoint(v);
    return new Vector3(Math.sin(angle) * x, y, Math.cos(angle) * z + centres.getPoint(v).z);
  };
}

// Author in centimetres, render in metres. Bake colour and joint weights into
// indexed surfaces so the same mesh works in WebGL and a standalone glTF file.
export class Sculpt {
  private positions: number[] = [];
  private normals: number[] = [];
  private colors: number[] = [];
  private bones: number[] = [];
  private weights: number[] = [];
  private triangles: Record<Finish, number[]> = { matte: [], metal: [], polished: [], check: [] };
  offset = new Vector3();

  private add(g: BufferGeometry, joint: Binding, paint: Paint, finish: Finish) {
    const base = this.positions.length / 3;
    const { position, normal, uv } = g.attributes;
    const p = new Vector3();
    const c = new Color();
    const a = index(typeof joint === 'string' ? joint : joint[0]);
    const b = typeof joint === 'string' ? 0 : index(joint[1]);
    for (let i = 0; i < position.count; i++) {
      p.fromBufferAttribute(position, i);
      const color = typeof paint === 'function' ? paint(uv.getX(i), uv.getY(i), p) : paint;
      c.set(color);
      this.colors.push(c.r, c.g, c.b);
      p.add(this.offset);
      this.positions.push(p.x / 100, p.y / 100, p.z / 100);
      this.normals.push(normal.getX(i), normal.getY(i), normal.getZ(i));
      const mix = typeof joint === 'string' ? 0 : joint[2](p);
      this.bones.push(a, b, 0, 0);
      this.weights.push(1 - mix, mix, 0, 0);
    }
    const indices = g.getIndex()!;
    for (let i = 0; i < indices.count; i++) this.triangles[finish].push(base + indices.getX(i));
    g.dispose();
  }

  oval(
    joint: Binding,
    paint: Paint,
    center: Point,
    radii: Point,
    rotation: Point = [0, 0, 0],
    finish: Finish = 'matte',
    segments = 18,
  ) {
    const g = new SphereGeometry(1, segments, Math.ceil(segments * 0.65));
    g.scale(...radii)
      .applyQuaternion(new Quaternion().setFromEuler(new Euler(...rotation)))
      .translate(...center);
    this.add(g, joint, paint, finish);
  }

  surface(
    joint: Binding,
    paint: Paint,
    columns: number,
    rows: number,
    point: (u: number, v: number) => Vector3,
    finish: Finish = 'matte',
    closed = true,
  ) {
    const g = new BufferGeometry(),
      positions: number[] = [],
      uv: number[] = [],
      indices: number[] = [];
    const width = closed ? columns : columns + 1;
    for (let j = 0; j <= rows; j++)
      for (let i = 0; i < width; i++) {
        const u = i / columns,
          v = j / rows;
        const p = point(u, v);
        positions.push(p.x, p.y, p.z);
        uv.push(u, v);
        if (i < columns && j < rows) {
          const a = j * width + i,
            b = j * width + ((i + 1) % width);
          indices.push(a, b, a + width, b, b + width, a + width);
        }
      }
    g.setIndex(indices);
    g.setAttribute('position', new Float32BufferAttribute(positions, 3));
    g.setAttribute('uv', new Float32BufferAttribute(uv, 2));
    g.computeVertexNormals();
    this.add(g, joint, paint, finish);
  }

  // Sweep a varying radius along a curve. A fluted profile gives the locks
  // of hair their direction without attaching hundreds of individual strands.
  stroke(joint: Binding, paint: Paint, path: RadiusPoint[], finish: Finish = 'matte', sides = 10, flutes = 0) {
    const curve = new CatmullRomCurve3(path.map(([x, y, z]) => new Vector3(x, y, z)));
    const n = Math.max(6, (path.length - 1) * 5);
    // Frenet frames are spaced by arc length. Sample the centre and radius
    // at that same distance, even when the control points are unevenly spaced.
    const { normals, binormals } = curve.computeFrenetFrames(n, false);
    const rings = normals.map((normal, k) => {
      const t = curve.getUtoTmapping(k / n);
      const segment = t * (path.length - 1);
      const i = Math.min(Math.floor(segment), path.length - 2);
      const radius = path[i][3] + (path[i + 1][3] - path[i][3]) * (segment - i);
      return { centre: curve.getPoint(t), normal, binormal: binormals[k], radius };
    });
    this.surface(
      joint,
      paint,
      sides,
      n,
      (u, v) => {
        const { centre, normal, binormal, radius } = rings[Math.round(v * n)];
        const angle = u * Math.PI * 2;
        const r = flutes ? radius * (1 + 0.043 * Math.cos(angle * flutes + v * 2)) : radius;
        return centre
          .clone()
          .addScaledVector(normal, Math.cos(angle) * r)
          .addScaledVector(binormal, Math.sin(angle) * r);
      },
      finish,
    );
  }

  finish() {
    const g = new BufferGeometry();
    g.setAttribute('position', new Float32BufferAttribute(this.positions, 3));
    g.setAttribute('normal', new Float32BufferAttribute(this.normals, 3));
    g.setAttribute('color', new Float32BufferAttribute(this.colors, 3));
    g.setAttribute('skinIndex', new Uint16BufferAttribute(this.bones, 4));
    g.setAttribute('skinWeight', new Float32BufferAttribute(this.weights, 4));
    const indices: number[] = [];
    const materials: MeshStandardMaterial[] = [];
    for (const finish of Object.keys(finishes) as Finish[]) {
      const tris = this.triangles[finish];
      if (!tris.length) continue;
      g.addGroup(indices.length, tris.length, materials.length);
      for (const value of tris) indices.push(value);
      materials.push(
        new MeshStandardMaterial({ name: finish, ...finishes[finish], vertexColors: true, side: DoubleSide }),
      );
    }
    g.setIndex(indices);
    const mesh = new SkinnedMesh(g, materials);
    const skeleton = seatedSkeleton();
    mesh.add(skeleton.bones[0]);
    mesh.bind(skeleton);
    mesh.receiveShadow = true;
    return mesh;
  }
}
