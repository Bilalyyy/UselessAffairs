import type { Point } from '../../stage';
import { Assembly, samples, shell, sides } from './foundry';

// Build the piston and enamel sleeve on the same axis. Keep a narrow
// exposed strip of metal between neighbouring shells at each articulation.
function sleeve(p: Assembly, a: Point, b: Point, r: number, end: number) {
  const m = p.m;
  const at = (t: number): Point => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
  p.shaft(m.black, a, b, r * 0.78, end * 0.82);
  for (const [t, w, k, finish] of [
    [0.02, 0.04, 0.89, m.steel],
    [0.06, 0.04, 0.9, m.gold],
    [0.105, 0.04, 0.94, m.bronze],
    [0.145, 0.04, 0.99, m.gold],
    [0.185, 0.665, 1.02, m.ivory],
    [0.85, 0.022, 1, m.gold],
    [0.872, 0.04, 0.96, m.bronze],
    [0.912, 0.05, 0.9, m.steel],
  ] as const) {
    const radius = (v: number) => k * (r + (end - r) * v + Math.sin(Math.PI * v) * 0.055 * r);
    p.shaft(finish, at(t), at(t + w), radius(t), radius(t + w));
  }
}

function hand(p: Assembly, s: number) {
  const m = p.m;
  p.oval(m.steel, [s * 43.82, 114, 46], [4.18, 3.57, 4.76]);
  p.oval(m.ivory, [s * 44.4, 113.04, 51.55], [6.81, 3.63, 7.2], s * -0.12);
  p.oval(m.black, [s * 44.4, 112.06, 52.35], [6.18, 2.92, 6.91]);
  for (let i = 0; i < 4; i++) {
    const x = 40.43 + i * 2.86;
    const z = [65.75, 66.5, 65.52, 63.84][i];
    const r = 1.31 - i * 0.044;
    const joints: Point[] = [
      [s * x, 113.88 - i * 0.28, 55.55],
      [s * (x + 0.84), 113.57 - i * 0.22, z - 5.68],
      [s * (x + 1.32), 112.04, z - 2.16],
      [s * (x + 1.46), 107.88 + r, z],
    ];
    for (let j = 0; j < 3; j++) {
      const start = joints[j],
        end = joints[j + 1];
      p.oval(m.gold, start, [r * 1.075, r * 1.075, r * 1.075]);
      p.shaft(m.ivory, start, end, r * 0.99, r * 0.92);
      p.oval(m.ivory, end, [r * 0.98, r * 0.98, r * 0.98]);
    }
  }
  p.oval(m.bronze, [s * 39.32, 112.02, 51.94], [2.93, 2.32, 3.2]);
  p.shaft(m.ivory, [s * 39.2, 112.12, 52], [s * 36.57, 111.69, 56.8], 1.97, 1.58);
  p.oval(m.gold, [s * 36.57, 111.69, 56.8], [1.67, 1.67, 1.67]);
  p.shaft(m.ivory, [s * 36.57, 111.69, 56.8], [s * 36.21, 109.38, 60.1], 1.47);
  p.oval(m.ivory, [s * 36.21, 109.38, 60.1], [1.47, 1.47, 1.47]);
}

export function arms(p: Assembly) {
  const m = p.m;
  for (const s of sides) {
    const elbow: Point = [s * 34.24, 128.2, 19.5];
    p.shaft(m.steel, [s * 19.54, 153.48, 1.55], [s * 28.6, 153.48, 1.55], 5.87);
    for (const x of [21.7, 23.5, 24.5])
      p.shaft(x === 23.5 ? m.black : m.gold, [s * x, 153.48, 1.55], [s * (x + 0.48), 153.48, 1.55], 6.59);
    p.oval(m.black, [s * 28.4, 151.22, 4.1], [6.53, 6.59, 6.04]);
    sleeve(p, [s * 27.35, 150.07, 3.95], elbow, 6.58, 5.35);
    // The floating shoulder cap curves out over the ball joint.
    const cap = (u: number, v: number): Point => {
      const a = u * Math.PI,
        b = 0.003 + v * 1.54;
      return [
        s * (24.23 + 12.72 * Math.sin(b) * Math.sin(a)),
        160.42 - 17.2 * (1 - Math.cos(b)) + 6.3 * Math.cos(a) * v * v * v,
        1.4 + 11.3 * Math.cos(a) * Math.sin(b) + 4.56 * v,
      ];
    };
    p.surface(m.ivory, 32, 22, cap);
    p.pipe(
      m.gold,
      0.51,
      samples(38, (u) => cap(u, 1)),
    );
    p.surface(m.bronze, 32, 2, (u, v) => {
      const [x, y, z] = cap(u, 1);
      return [x - s * 1.15 * v, y - 0.46 * v, z + (5 - z) * 0.16 * v];
    });

    p.pipe(
      m.gold,
      0.43,
      samples(20, (v) => cap(0, v)),
    );
    p.pipe(
      m.bronze,
      0.32,
      samples(20, (v) => cap(1, v)),
    );
    p.oval(m.steel, elbow, [5.08, 5.15, 5.04]);
    for (const [d, r, finish] of [
      [0, 5.16, m.gold],
      [1.25, 5, m.bronze],
      [2.26, 4.28, m.black],
      [3.33, 3.84, m.gold],
      [4.1, 2.93, m.steel],
    ] as const) {
      const [x, y, z] = elbow;
      p.shaft(finish, [x + s * (d - 0.42), y, z], [x + s * (d + 0.42), y, z], r);
    }
    sleeve(p, [s * 35.1, 127.1, 21.5], [s * 44.1, 113.85, 47.88], 6.18, 4.02);
    hand(p, s);
  }
}

export function lowerBody(p: Assembly) {
  const m = p.m;
  shell(p, m.ivory, [
    [85, 13.4, 11.3, 0],
    [93, 20, 12.3, 0],
    [99, 20, 12.9, 0],
    [110, 16.8, 14.3, 0],
    [115, 15.2, 15.61, 0],
    [119, 15.66, 16.31, 0],
  ]);
  for (const [y, r, finish] of [
    [100, 20, m.bronze],
    [99, 20.3, m.navy],
    [96.5, 20.1, m.gold],
  ] as const) {
    shell(p, finish, [
      [y - 1.5, r, 14, 0],
      [y, r + 0.16, 14.2, 0],
      [y + 0.1, r, 14, 0],
    ]);
  }
  p.surface(m.navy, 22, 13, (u, v) => {
    const x = (2 * u - 1) * (12.35 - 1.78 * Math.sin(v * 3.14));
    return [x, 96 + 22.9 * v, 11 + 7.27 * v - 0.005 * x * x];
  });
  for (const s of sides) {
    p.pipe(
      m.gold,
      0.35,
      samples(22, (v) => {
        const x = s * (12.35 - 1.78 * Math.sin(v * 3.14));
        return [x, 96 + 22.9 * v, 11 + 7.27 * v - 0.005 * x * x];
      }),
    );
    p.pipe(m.gold, 0.28, [
      [s * 0.12, 118.5, 18.37],
      [s * 7.2, 118.5, 18.05],
      [s * 12.16, 118.5, 17.58],
    ]);
    p.oval(m.gold, [s * 6.35, 116.7, 17.48], [0.96, 0.96, 0.69]);
    const hip: Point = [s * 10.53, 89, 0],
      knee: Point = [s * 12.89, 49.24, 1.33],
      ankle: Point = [s * 13.78, 7.8, -1.38];
    sleeve(p, hip, knee, 8.38, 6.11);
    sleeve(p, knee, ankle, 6.77, 4.78);
    p.oval(m.steel, knee, [6.8, 6.45, 6.47]);
    p.oval(m.gold, [knee[0], knee[1], 6.61], [4.52, 4.8, 2.01]);
    p.box(m.steel, [ankle[0], 2.15, 4.86], [13.3, 4.3, 26], 1.63);
    p.box(m.ivory, [ankle[0], 6.03, 4.85], [12.74, 6.71, 25.2], 3.27);
  }
}
