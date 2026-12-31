import { BufferGeometry, Float32BufferAttribute, Vector3 } from 'three';
import type { Point } from '../../stage';
import { samples, sides } from '../assembly';
import { Part, type Wardrobe } from './palette';

// A shallow widow's peak dips between the brows. The cap continues
// down the back of the head, with its grain running towards the ears.
function cap(a: number, t: number): Point {
  const front = Math.max(0, Math.cos(a));
  const edge =
    0.4 * front +
    0.21 * Math.sin(a) ** 2 -
    0.28 * (1 - front) -
    0.22 * Math.exp(-Math.abs(Math.sin(a)) * 6) * front;
  const b = edge + (1.55 - edge) * t;
  return [6.12 * Math.sin(a) * Math.cos(b), 5.6 * Math.sin(b) + 0.19, 5.2 * Math.cos(a) * Math.cos(b) - 0.17];
}

// Tapered locks are part of the exported silhouette, including in viewers
// without the gallery's renderer. Use a local sequence for repeatable exports.
function fur(p: Part) {
  let seed = 1501;
  function random() {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 4294967296;
  }
  const batches = new Map<Wardrobe[keyof Wardrobe], number[]>();
  function tuft(m: Wardrobe[keyof Wardrobe], [x, y, z]: Point, dx: number, dy: number, dz: number) {
    const data = batches.get(m) ?? [];
    const width = 0.06 + 0.084 * random();
    const l = Math.hypot(dx, dy);
    const nx = (width * dy) / l,
      ny = (-width * dx) / l;
    data.push(x - nx, y - ny, z, x + nx, y + ny, z, x + dx, y + dy, z + dz);
    batches.set(m, data);
  }
  const m = p.m;
  for (const s of sides) {
    for (let i = 0; i < 1450; i++) {
      const a = s * random() * 2.19,
        t = random() * 0.98;
      const pos = cap(a, t);
      const color = random() < 0.38 ? m.crown : m.chestnut;
      tuft(
        color,
        pos,
        s * (0.12 + random() * 0.43) * (1 - t * 0.73),
        (0.07 + random() * 0.35) * (t * 1.7 - 0.57),
        0.07 + random() * 0.12,
      );
    }
    for (let i = 0; i < 650; i++) {
      const t = random(),
        b = random() - 0.5;
      const z = 4.66 + 0.92 * Math.sqrt(Math.max(0, 1 - (t * 2 - 1) ** 2 - 3 * b * b));
      tuft(
        random() < 0.25 ? m.honey : m.biscuit,
        [s * (0.32 + 3.63 * t), 0.84 + t * 0.97 + b * 1.37, z],
        s * (0.39 + random() * 0.76),
        0.29 + random() * 0.28,
        0.06,
      );
    }
    for (let i = 0; i < 1400; i++) {
      const a = 0.42 + random() * 1.67,
        b = random() * 1.48 - 1.14;
      const x = 6.08 * Math.sin(a) * Math.cos(b),
        y = 5.15 * Math.sin(b) - 0.29,
        z = 5.05 * Math.cos(a) * Math.cos(b);
      const color = random();
      tuft(
        color < 0.3 ? m.honey : color < 0.85 ? m.biscuit : m.pale,
        [x * s, y, z],
        s * (0.29 + 0.53 * random()),
        b * 0.64 + random() * 0.3 - 0.21,
        0.14 + random() * 0.29,
      );
    }
  }
  for (const [material, data] of batches) {
    const g = new BufferGeometry();
    g.setAttribute('position', new Float32BufferAttribute(data, 3));
    // Shade the coat as a continuous volume instead of lighting every
    // strand as a separate flat blade.
    const normal = new Vector3();
    const normals = new Float32Array(data.length);
    for (let i = 0; i < data.length; i += 3) {
      normal.fromArray(data, i).normalize().toArray(normals, i);
    }
    g.setAttribute('normal', new Float32BufferAttribute(normals, 3));
    p.add(material, g);
  }
}

function eyes(materials: Wardrobe) {
  const p = new Part(materials),
    m = p.m;
  for (const s of sides) {
    const x = s * 1.57;
    p.oval(m.dark, [x, 0, 4.84], [1.11, 0.83, 0.52], s * 0.22);
    p.oval(m.white, [x, 0, 4.94], [0.99, 0.71, 0.56], s * 0.22);
    p.oval(m.dark, [x * 0.94, 0, 5.27], [0.81, 0.78, 0.32]);
    p.oval(m.iris, [x * 0.94, 0.01, 5.36], [0.7, 0.69, 0.31]);
    p.oval(m.pupil, [x * 0.94, 0.05, 5.47], [0.46, 0.52, 0.28]);
    p.oval(m.glint, [x * 0.94 - 0.18, 0.24, 5.73], [0.126, 0.126, 0.057]);
    p.oval(m.glint, [x * 0.94 + 0.26, -0.23, 5.69], [0.051, 0.051, 0.043]);
  }
  return p.finish('CymbalistEyes');
}

export function head(materials: Wardrobe) {
  const p = new Part(materials),
    m = p.m;
  p.oval(m.biscuit, [0, -0.29, 0], [6.08, 5.15, 5.05]);
  p.surface(m.crown, 72, 30, (u, v) => cap((2 * u - 1) * Math.PI, v));
  p.oval(m.crown, [0, 5.55, -0.17], [1.23, 0.24, 1.15]);
  fur(p);
  for (const s of sides) {
    // Concentric ear folds, with the inner concha set behind the rolled rim.
    p.oval(m.honey, [s * 6, 0.18, -0.84], [1.86, 2.44, 0.95], -s * 0.32);
    p.oval(m.skin, [s * 6.27, 0.19, -0.31], [1.5, 2.21, 0.69], -s * 0.32);
    p.oval(m.fold, [s * 6.33, 0.19, 0.05], [1.16, 1.78, 0.43], -s * 0.32);
    p.pipe(
      m.nose,
      0.19,
      samples(20, (t) => {
        const a = -1.18 + t * 4.58;
        return [s * (6.23 + 1.22 * Math.cos(a) + 0.44 * Math.sin(a)), 0.23 + 1.82 * Math.sin(a), 0.37];
      }),
    );
    p.oval(m.skin, [s * 5.96, -0.46, 0.37], [0.59, 0.83, 0.27], s * 0.43);
    p.oval(m.honey, [s * 2.2, 0.12, 3.31], [2.58, 2.42, 1.39], s * 0.29);
    p.oval(m.skin, [s * 1.74, -0.35, 4.01], [2.02, 2.15, 1.08], s * 0.24);
    p.oval(m.fold, [s * 1.63, -0.01, 4.53], [1.61, 1.36, 0.56], s * 0.19);
    p.pipe(
      m.skin,
      0.147,
      samples(16, (t) => [
        s * (0.47 + 2.62 * t),
        -0.23 - 0.96 * Math.sin(t * Math.PI) - 0.27 * (1 - t),
        4.91 + 0.25 * Math.sin(t * Math.PI) - 0.44 * t * t,
      ]),
    );
    // The lowered inner brow hides the top of the iris.
    p.oval(m.honey, [s * 1.8, 1.04, 4.73], [2.1, 0.71, 0.82], s * 0.33);
    p.oval(m.biscuit, [s * 2.16, 1.43, 4.46], [2.33, 0.71, 0.83], s * 0.27);
    p.pipe(m.fold, 0.094, [
      [s * 0.41, 0.15, 5.29],
      [s * 1.1, 0.29, 5.61],
      [s * 1.87, 0.57, 5.58],
      [s * 2.62, 0.77, 5.18],
    ]);
  }
  // Short projecting muzzle, a broad nose and a deliberately unsmiling mouth.
  p.oval(m.skin, [0, -2.94, 4.18], [2.64, 2.31, 1.93]);
  p.oval(m.skin, [0, -1.19, 4.74], [1.21, 1.99, 1.14]);
  p.oval(m.nose, [0, -1.95, 5.73], [1.04, 0.66, 0.63]);
  for (const s of sides) {
    p.oval(m.fold, [s * 0.51, -2.12, 6.22], [0.37, 0.18, 0.11], s * 0.52);
    p.oval(m.dark, [s * 0.49, -2.13, 6.28], [0.25, 0.107, 0.093], s * 0.52);
  }
  p.pipe(m.fold, 0.036, [
    [0, -2.41, 6.1],
    [0, -3, 6.1],
    [0, -3.46, 6.04],
  ]);
  p.pipe(
    m.dark,
    0.084,
    samples(18, (t) => {
      const x = t * 2 - 1;
      return [
        x * 1.78,
        -3.52 - 0.29 * x * x,
        4.18 + 1.93 * Math.sqrt(1 - ((x * 1.78) / 2.64) ** 2 - ((0.58 + 0.29 * x * x) / 2.31) ** 2),
      ];
    }),
  );
  const face = p.finish('CymbalistHead');
  face.position.set(0, 22.64, -4.36);
  face.add(eyes(materials));
  return face;
}
