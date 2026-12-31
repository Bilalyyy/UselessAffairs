import { Group, MathUtils } from 'three';
import type { Point } from '../../stage';
import { Assembly, samples, sides } from './foundry';

export const hinges = ['HatchLeft', 'HatchRight'] as const;
// Coordinates in the Minister's frame. The mount is at the centre of the
// reserved floor, with +Z towards the lectern. Measurements are centimetres.
export const compartment = { floor: [0, 120, 4] as Point, width: 24, height: 29, depth: 20 };

const width = (v: number) => 12.6 + 4.8 * Math.sin(1.72 * v);
const height = (u: number, v: number) => 119 + (39.5 - 3.75 * u * u) * v;
const front = (x: number) => 18.45 - 0.005 * x * x;

function panel(s: number, u: number, v: number, offset: number): Point {
  const x = 0.13 + (width(v) - 0.13) * u;
  return [s * x, height(u, v), front(x) + offset];
}

function crest(p: Assembly, s: number) {
  const m = p.m;
  // Split the seal at the same seam as the leaves, including its central dot.
  function line(x: number, y: number, endX: number, endY: number, r: number) {
    p.shaft(m.gold, [s * x, y, front(x) + 0.12], [s * endX, endY, front(endX) + 0.12], r);
  }
  line(0.14, 151.1, 5.22, 147.7, 0.23);
  for (const [y, w] of [
    [147.69, 5.3],
    [141.85, 5.12],
    [140.69, 5.68],
  ])
    line(0.13, y, w, y, 0.24);
  for (const x of [1.23, 3.73]) {
    line(x, 142.78, x, 146.68, 0.29);
    for (const y of [142.78, 146.68]) line(x - 0.5, y, x + 0.5, y, 0.14);
  }
  p.oval(m.gold, [s * 0.29, 149, 18.55], [0.21, 0.46, 0.16]);
}

export function door(p: Assembly, s: number) {
  const m = p.m;
  for (const z of [0, -1.04]) {
    p.surface(m.navy, 20, 28, (u, v) => panel(s, u, v, z));
    for (const v of [0, 1])
      p.pipe(
        m.gold,
        0.21,
        samples(18, (u) => panel(s, u, v, z)),
      );
    p.pipe(
      m.gold,
      0.24,
      samples(28, (v) => panel(s, 1, v, z)),
    );
    p.pipe(
      z === 0 ? m.steel : m.gold,
      0.1,
      samples(18, (v) => panel(s, 0, v, z)),
    );
  }
  for (const end of [0, 1]) {
    p.surface(m.bronze, 20, 1, (u, v) => panel(s, u, end, -v * 1.04));
    p.surface(end ? m.bronze : m.black, 1, 28, (u, v) => panel(s, end, v, -u * 1.04));
  }
  crest(p, s);
  p.oval(m.bronze, [s * 6.35, 121.22, 18.32], [1.12, 1.12, 0.43]);
  p.oval(m.gold, [s * 6.35, 121.22, 18.59], [0.84, 0.84, 0.57]);
  for (const y of [129.5, 149.5]) {
    const reach = 17.9 - width((y - 119) / 36) + 2.08;
    p.box(m.gold, [s * (17.9 - reach / 2), y, 16.45], [reach, 2.92, 0.95], 0.16);
    p.shaft(m.gold, [s * 17.9, y - 1.24, 17.35], [s * 17.9, y + 1.24, 17.35], 0.61);
    for (const dy of [-0.83, 0.83])
      p.oval(m.bronze, [s * (width((y - 119) / 36) - 1.35), y + dy, 15.81], [0.28, 0.28, 0.19]);
  }
  return p.finish(hinges[s === -1 ? 0 : 1], [s * 17.9, 138, 17.35]);
}

// The front edge continues around the open bay. Neither the shell nor its
// interior lining crosses the opening, even with the doors entirely removed.
export function breastplate(p: Assembly) {
  const m = p.m;
  for (const s of sides) {
    function side(u: number, v: number): Point {
      const w = width(v) + 0.53;
      const a = u * Math.PI * 0.67;
      const r = 15.45 + 7.8 * Math.sin(1.75 * v);
      return [
        s * (w + (r - w) * Math.sin(a)),
        height(1, v) + Math.sin(2.48 * u) * v * 5.62,
        16.62 - 7.89 * u - 20.16 * u * u,
      ];
    }
    p.surface(m.ivory, 30, 38, side);
    p.pipe(
      m.bronze,
      0.12,
      samples(26, (v) => side(0.76, v)),
    );
    p.pipe(
      m.ivory,
      0.48,
      samples(26, (v) => side(0.16, v)),
    );
    p.pipe(
      m.gold,
      0.31,
      samples(28, (v) => side(0, v)),
    );
    p.pipe(
      m.navy,
      0.59,
      samples(28, (v) => side(0.04, v)),
    );
    p.surface(m.ivory, 14, 28, (u, v) => {
      const [x, y, z] = side(1, v);
      return [x * (1 - u), y, z - 3.5 * Math.sin((u * Math.PI) / 2)];
    });
    p.surface(m.walnut, 12, 28, (u, v) => [s * (width(v) + 0.45), height(1, v), 16.68 - 26 * u]);
    for (const end of [0, 1]) {
      p.surface(m.walnut, 16, 4, (u, v) => [s * u * (width(end) + 0.46), height(u, end), 16.6 - 26 * v]);
      p.pipe(
        m.gold,
        0.34,
        samples(20, (u) => [s * u * (width(end) + 0.46), height(u, end), 16.8]),
      );
    }
    for (const y of [129.5, 149.5]) {
      p.shaft(m.bronze, [s * 17.9, y - 2.15, 17.35], [s * 17.9, y + 2.15, 17.35], 0.52);
      p.box(m.bronze, [s * 17.52, y, 16.27], [1.43, 3.65, 1.36], 0.16);
      for (const d of [-2, -0.88, 0.88, 2])
        p.shaft(m.gold, [s * 17.9, y + d - 0.16, 17.35], [s * 17.9, y + d + 0.16, 17.35], 0.585);
    }
    // Porcelain shoulders above a high, flared uniform collar.
    p.surface(m.ivory, 22, 22, (u, v) => {
      const [x, y, z] = side(u, 1);
      const rise = 1 - Math.cos(v * 1.57);
      return [x * (1 - v) + s * 8.4 * v, y + (164 - y) * rise, z * (1 - 0.42 * v) + 2 * Math.sin(v * 3.14)];
    });
    p.surface(m.navy, 20, 10, (u, v) => [
      s * u * (17.98 - 10 * v),
      height(u, 1) + v * (3 + 4 * u * u),
      16.89 - 7.8 * v,
    ]);
    p.pipe(
      m.gold,
      0.23,
      samples(18, (v) => [s * (17.98 - 10 * v), height(1, 1) + 7 * v, 16.91 - 7.8 * v]),
    );
    p.surface(m.navy, 14, 7, (u, v) => [s * u * 2.35, 158.59 + v * 2.97, 16.8 - v * 3.8]);
    p.surface(m.navy, 30, 6, (u, v) => {
      const a = 0.23 + u * (Math.PI - 0.23),
        r = 10.3 - 1.36 * v;
      return [s * r * Math.sin(a), 158.6 + 8.7 * v - 2.4 * Math.exp(-u * 20), r * Math.cos(a) + 2];
    });
    for (const [r, finish] of [
      [9.1, m.ivory],
      [8.45, m.gold],
    ] as const) {
      p.pipe(
        finish,
        finish === m.ivory ? 0.66 : 0.27,
        samples(36, (u) => {
          const a = 0.23 + u * (Math.PI - 0.23);
          return [s * r * Math.sin(a), 167.3 - 2.4 * Math.exp(-u * 20), r * Math.cos(a) + 2];
        }),
      );
    }
    p.pipe(m.ivory, 0.71, [
      [s * 2.22, 158.59, 16],
      [s * 2.53, 162, 13.1],
      [s * 2.42, 164.4, 11.6],
      [s * 2.1, 164.9, 10.7],
    ]);
    p.pipe(m.gold, 0.245, [
      [s * 3.02, 158.52, 16],
      [s * 3.32, 162, 13.4],
      [s * 3.16, 164.4, 11.8],
      [s * 2.83, 165.65, 10.68],
    ]);
    p.oval(m.gold, [s * 5.8, 159.56, 14.21], [1.13, 1.13, 1.03]);
  }
  // Exposed spine and rear service plates are visible from the public gallery.
  p.oval(m.navy, [0, 159.7, -3.8], [16.56, 4.4, 11.13]);
  p.shaft(m.black, [0, 158.9, 0], [0, 161.7, 0], 6.27);
  p.surface(m.navy, 28, 30, (u, v) => {
    const x = (u * 2 - 1) * (8.8 + 5.9 * Math.sin(v * 1.85));
    return [x, 118 + 40.64 * v, -15.56 + 0.009 * x * x];
  });
  for (const side of sides) {
    p.pipe(
      m.gold,
      0.34,
      samples(26, (v) => {
        const x = side * (8.8 + 5.9 * Math.sin(v * 1.85));
        return [x, 118 + 40.64 * v, -15.57 + 0.009 * x * x];
      }),
    );
    p.pipe(m.gold, 0.32, [
      [0, 158.63, -15.63],
      [side * 8, 158.63, -15.04],
      [side * 14.5, 158.63, -13.66],
    ]);
    for (const y of [123, 154]) p.oval(m.gold, [side * 7.81, y, -15.08], [0.82, 0.82, 0.62]);
  }
  for (let i = 0; i < 6; i++) p.box(m.bronze, [0, 135 + i * 2.28, -15.63], [12.29, 0.56, 0.69], 0.22);
}

export function mount() {
  const group = new Group();
  group.name = 'CymbalistMount';
  const { floor, width, height, depth } = compartment;
  group.position.set(...floor);
  group.userData.clearanceCentimetres = { width, height, depth };
  return group;
}

export function hatchAngle(progress: number) {
  return MathUtils.degToRad(116) * MathUtils.smoothstep(progress, 0, 1);
}
