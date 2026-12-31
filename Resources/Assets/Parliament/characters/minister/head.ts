import type { Point } from '../../stage';
import { Assembly, samples, section, shell, sides } from './foundry';

// Half-sections from the bridge of the nose to the temple. The empty strip
// between these two edges is the recessed optical socket.
const brow = [
  [0, 184.85, 11],
  [1.55, 185.02, 10.85],
  [3.35, 185.58, 10.35],
  [5.35, 186, 9.35],
  [6.95, 186.06, 8.02],
  [7.98, 185.6, 6.64],
  [8.5, 184.9, 5],
  [9, 184.75, 3],
  [9.45, 184.8, 0],
];
const cheek = [
  [0, 184.9, 10.96],
  [1.44, 184.45, 10.05],
  [2.01, 183.04, 9.85],
  [3.6, 182.85, 9.38],
  [5.1, 182.89, 8.9],
  [6.8, 183.24, 7.8],
  [7.96, 183.99, 6.36],
  [8.5, 184.85, 4.95],
  [9.45, 184.8, 0],
];

function face(p: Assembly) {
  const m = p.m;
  const jaw = [
    [170.55, 1.6, 4.9, 3.1],
    [170.9, 3.6, 7.4, 2.4],
    [172.5, 5.76, 8.7, 1.2],
    [174, 7.3, 9.22, 0.6],
    [176.3, 7.84, 9.61, 0.2],
    [178.9, 8.0, 9.76, 0],
    [180.2, 8.4, 9.64, 0],
    [181.4, 8.9, 9.58, 0],
  ];
  for (const s of sides) {
    const edge = (values: number[][], u: number): Point => {
      const [x, y, z] = section(values, u);
      return [s * x, y, z];
    };
    const skull = (t: number): Point => [
      s * 9.9 * Math.sin((t * Math.PI) / 2),
      188.3,
      10.1 * Math.cos((t * Math.PI) / 2),
    ];
    p.surface(m.ivory, 40, 36, (u, q) => {
      if (q >= 1 / 3) {
        const a = (u * Math.PI) / 2,
          b = (q - 1 / 3) * 1.5 * 1.57;
        return [
          s * 9.9 * Math.sin(a) * Math.cos(b),
          188.3 + 8.35 * Math.sin(b),
          10.1 * Math.cos(a) * Math.cos(b),
        ];
      }
      const v = 3 * q;
      const [x, y, z] = edge(brow, u);
      const [a, b, c] = skull(u);
      const blend = v * (2 - v);
      return [x + (a - x) * blend, y + (b - y) * v, z + (c - z) * blend];
    });
    p.pipe(
      m.ivory,
      0.21,
      samples(32, (u) => edge(brow, u)),
    );
    p.pipe(
      m.bronze,
      0.085,
      samples(32, (u) => {
        const [x, y, z] = edge(brow, u);
        return [x, y - 0.2, z - 0.12];
      }),
    );
    // The visor slopes inwards above the cheekbones. A small raised ridge
    // runs from the eye bridge down the centre of the porcelain mask.
    const mask = (u: number, v: number): Point => {
      const [y, w, d, offset] = section(jaw, v);
      const x = Math.sin((Math.PI * u) / 2);
      const bridge = 1.22 * Math.exp(-x * x * 62) * Math.max(0, (y - 177) / 4.4);
      const lips = 0.32 * Math.exp(-((y - 176) ** 2) / 1.1 - 4 * x * x);
      return [s * w * x, y, offset + d * Math.cos((u * Math.PI) / 2) + bridge + lips];
    };
    p.surface(m.ivory, 44, 42, (u, row) => {
      if (row <= 34 / 42) return mask(u, (row * 42) / 34);
      const v = (row * 42 - 34) / 8;
      const [x, y, z] = mask(u, 1),
        [a, b, c] = edge(cheek, u);
      return [x + (a - x) * v, y + (b - y) * v, z + (c - z) * v];
    });
    p.pipe(
      m.ivory,
      0.108,
      samples(30, (u) => edge(cheek, u)),
    );
    p.surface(m.black, 36, 5, (u, v) => {
      const [x, y, z] = edge(cheek, u),
        [a, b, c] = edge(brow, u);
      return [x + (a - x) * v, y + (b - y) * v, z + (c - z) * v - 0.7 * Math.sin(Math.PI * v) - 0.08];
    });
    // The luminous lens sits inside a concentric blackened brass cup.
    const x = 3.94 * s;
    p.oval(m.steel, [x, 184.05, 9.04], [1.74, 1.13, 0.61], s * 0.12);
    for (const [finish, r, z] of [
      [m.black, 1.05, 9.76],
      [m.iris, 0.84, 9.84],
      [m.blue, 0.65, 9.91],
      [m.iris, 0.48, 9.97],
      [m.black, 0.31, 10.01],
    ] as const) {
      p.shaft(finish, [x, 184.03, z - 0.18], [x, 184.03, z], r);
    }
    p.oval(m.blue, [x - 0.19, 184.28, 10.04], [0.115, 0.115, 0.05]);
    const seam: [[number, number], ...number[][]] = [
      [0.66, 0.12],
      [0.44, 0.28],
      [0.39, 0.45],
      [0.41, 0.67],
      [0.47, 0.8],
      [0.64, 0.92],
      [0.91, 1],
    ];
    p.pipe(
      m.bronze,
      0.114,
      seam.map(([u, v]) => mask(u, v)),
    );
    p.pipe(
      m.bronze,
      0.074,
      samples(12, (t) => {
        const [a, b, c] = edge(brow, 0.61 + 0.035 * t);
        const [x, y, z] = skull(0.61 + 0.035 * t);
        return [a + (x - a) * t * (2 - t), b + (y - b) * t, c + (z - c) * t * (2 - t)];
      }),
    );
    p.pipe(
      m.bronze,
      0.07,
      samples(12, (t) => {
        const a = ((0.645 + 0.24 * t) * Math.PI) / 2,
          b = 0.8 * t;
        return [
          s * 9.9 * Math.sin(a) * Math.cos(b),
          188.3 + 8.35 * Math.sin(b),
          10.1 * Math.cos(a) * Math.cos(b),
        ];
      }),
    );
  }
  // An independent grille can carry the voice signal without lighting the gaskets.
  const grille = m.black.clone();
  grille.name = 'VoiceGrille';
  p.pipe(
    grille,
    0.139,
    samples(20, (t) => {
      const x = (t - 0.5) * 6.45;
      return [
        x,
        175.98 - 0.016 * x * x,
        0.26 + 9.55 * Math.sqrt(1 - (x / 7.78) ** 2) + 0.34 * Math.exp(-4 * (x / 7.78) ** 2),
      ];
    }),
  );
  p.surface(m.ivory, 64, 20, (u, v) => {
    const a = Math.PI * (u + 0.5),
      b = 1.57 * v;
    return [9.9 * Math.sin(a) * Math.cos(b), 188.3 + 8.35 * Math.sin(b), 10.1 * Math.cos(a) * Math.cos(b)];
  });
  // Rear helmet, behind the auditory motors.
  p.surface(m.ivory, 32, 28, (u, v) => {
    const [y, w, d, z] = section([...jaw, [184.8, 9.45, 9.4, 0], [188.3, 9.9, 10.1, 0]], v);
    const a = (u + 0.5) * Math.PI;
    return [w * Math.sin(a), y, z + d * Math.cos(a)];
  });
  p.oval(m.steel, [0, 175, 0], [6.4, 5.2, 6.95]);
}

export function head(p: Assembly) {
  face(p);
  const m = p.m;
  for (const s of sides) {
    for (const [a, b, r, finish] of [
      [7.2, 9.8, 5.9, m.black],
      [9.7, 10.28, 5.6, m.steel],
      [10.2, 10.65, 5.35, m.gold],
      [10.6, 11.32, 5.12, m.bronze],
      [11.3, 11.56, 4.9, m.gold],
      [11.55, 11.7, 4.45, m.navy],
      [11.7, 11.8, 3.72, m.gold],
      [11.8, 11.92, 3.48, m.navy],
      [11.92, 12, 1.08, m.gold],
    ] as const) {
      p.shaft(finish, [s * a, 182.05, (a - 8) * 0.25], [s * b, 182.05, (b - 8) * 0.25], r);
    }
    for (let i = 0; i < 8; i++) {
      const a = (i * Math.PI) / 4;
      p.oval(
        m.gold,
        [s * (11.94 - 0.64 * Math.sin(a)), 182.05 + 2.6 * Math.cos(a), 1 + 2.6 * Math.sin(a)],
        [0.17, 0.19, 0.17],
      );
    }
  }
  return p.finish('MinisterHead', [0, 171.6, 0]);
}

export function neck(p: Assembly) {
  const m = p.m;
  shell(p, m.black, [
    [158, 4, 4, 0],
    [166, 4.5, 4.5, 0],
    [172, 5.1, 5, 0],
  ]);
  for (let i = 0; i < 9; i++) {
    const y = 159.8 + i * 1.31;
    p.shaft(i % 2 ? m.gold : m.steel, [0, y, 0], [0, y + 0.74, 0], 4.9);
    p.shaft(m.bronze, [0, y + 0.08, 0], [0, y + 0.28, 0], 5);
  }
  for (const s of sides)
    for (const z of [-2.45, 2.45]) {
      p.shaft(m.steel, [s * 4, 159, z], [s * 5.66, 173, z], 1.08);
      p.shaft(m.gold, [s * 4.62, 164, z], [s * 5.36, 170.2, z], 0.77);
      for (let i = 0; i < 4; i++)
        p.shaft(m.bronze, [s * (4.9 + i * 0.1), 166 + i, z], [s * (4.91 + i * 0.1), 166.26 + i, z], 1.17);
    }
}
