import { Color, Vector3 } from 'three';
import type { Paint, Sculpt } from '../sculpt';
import type { Portrait } from './portrait';

const tau = Math.PI * 2;
const strand =
  (tint: number): Paint =>
  (u, v) =>
    new Color(tint).multiplyScalar(0.86 + 0.26 * Math.cos(7 * tau * u + v * 3));

// The lower edge follows a swept hairline. Varying the start latitude
// exposes the forehead without putting a separate cap across the brow.
export function comb(s: Sculpt, face: Portrait, height = 22, recession = 0, part = 0) {
  const w = face.contour[3] + 1.88;
  s.surface(
    'head',
    (u, v) => new Color(face.hair).multiplyScalar(0.85 + 0.22 * Math.sin((u * 42 + v * 1.8) * tau)),
    128,
    30,
    (u, v) => {
      const a = u * tau;
      const edge = -0.12 + 0.84 * Math.cos(a) + recession * Math.max(0, Math.cos(a)) + part * Math.sin(a);
      const b = edge + (1.569 - edge) * v;
      const r = Math.cos(b) * (1 + 0.016 * Math.sin((u * 42 + v * 1.8) * tau));
      return new Vector3(w * r * Math.sin(a), 34.5 + height * Math.sin(b), 22.6 * r * Math.cos(a) - 1);
    },
  );
}

export function parting(s: Sculpt, face: Portrait) {
  comb(s, face, 22, 0, -0.15);
  for (let i = 0; i < 6; i++) {
    s.stroke(
      'head',
      strand(face.hair),
      [
        [-15, 44, 9 - i, 1.62],
        [-9, 49 + i * 1.45, 14 - i * 2, 3.12],
        [2, 48.8 + i * 1.54, 17 - i * 2.6, 3.75],
        [13, 45 + i * 1.05, 14 - i * 2, 3.14],
        [18.5, 39 + i, 7 - i, 2.47],
        [19, 33, 0 - i, 0.35],
      ],
      'matte',
      18,
      7,
    );
  }
}

export function sideburns(s: Sculpt, face: Portrait, length: number) {
  for (const d of [-1, 1]) {
    const w = face.contour[3];
    for (let i = 0; i < 3; i++)
      s.stroke(
        'head',
        strand(face.hair),
        [
          [d * (w - 2), 41, 4, 2],
          [d * (w - 0.4), 34, 6 + i * 1.65, 2.6],
          [d * (w - 1), 25, 7 + i * 1.72, 2.22],
          [d * (w - 2 - i), 25 - length, 7 + i * 1.91, 0.31],
        ],
        'matte',
        14,
        5,
      );
  }
}

export function whiskers(s: Sculpt, face: Portrait, shape: 'pencil' | 'walrus' | 'curl') {
  const curl = shape === 'curl',
    bushy = shape === 'walrus';
  for (const d of [-1, 1]) {
    for (let i = 0; i < (bushy ? 4 : 2); i++) {
      const h = 18.6 - i * (bushy ? 0.85 : 0.44);
      s.stroke(
        'head',
        strand(face.hair),
        [
          [0, h, 21.4, 0.66],
          [d * 2.35, h + 0.35, 22.35, bushy ? 2.15 : 1.21],
          [d * 6, h, 21.9, bushy ? 2.37 : 1.12],
          [d * 9.3, h - (bushy ? 1.95 : 1.06), 19.8, bushy ? 2.06 : 0.87],
          [d * (curl ? 14 : 11.4), h + (curl ? 0.5 : bushy ? -5 : -2), curl ? 19 : 16.9, curl ? 0.91 : 0.08],
          ...(curl
            ? ([
                [d * 14.5, h + 3, 18.7, 0.62],
                [d * 12.42, h + 3.2, 19, 0.08],
              ] as [number, number, number, number][])
            : []),
        ],
        'matte',
        15,
        6,
      );
    }
  }
}

export function bob(s: Sculpt, face: Portrait) {
  comb(s, face, 23);
  for (const d of [-1, 1]) {
    for (let i = 0; i < 9; i++) {
      const a = i * 0.26;
      const x = d * 20.7 * Math.cos(a - 0.3),
        z = -19.5 * Math.sin(a - 0.3);
      s.stroke(
        'head',
        strand(face.hair),
        [
          [x * 0.42, 52, z * 0.55, 2],
          [x * 0.92, 44, z + 1, 4.25],
          [x * 1.06, 30, z + 1, 4.24],
          [x * 1.09, 19, z + 1, 4.96],
          [x * 0.94, 14 + i * 0.21, z + 1, 3.66],
          [x * 0.79, 16, z, 0.81],
        ],
        'matte',
        15,
        6,
      );
    }
  }
  // Blunt fringe with an asymmetric sweep.
  for (let i = -6; i <= 6; i++) {
    const x = i * 2.57;
    s.stroke(
      'head',
      strand(face.hair),
      [
        [x * 0.55, 54, 4, 1.9],
        [x * 0.87, 50, 14 - 0.021 * x * x, 2.9],
        [x, 44.1 + x * 0.15, 17.68 - 0.024 * x * x, 2.37],
        [x + 0.8, 42.6 + x * 0.15, 16.3 - 0.024 * x * x, 0.2],
      ],
      'matte',
      15,
      5,
    );
  }
}

export function curls(s: Sculpt, face: Portrait, radius: number) {
  // Stagger the rows along the crown so the curls interlock at the temples.
  comb(s, face, 21);
  for (let j = 0; j < 5; j++) {
    const n = [21, 19, 16, 11, 5][j];
    for (let i = 0; i < n; i++) {
      const a = (tau * (i + 0.5 * (j % 2))) / n;
      const start = -0.12 + 0.89 * Math.cos(a);
      const b = start + ((1.54 - start) * j) / 4.7;
      const r = radius * (1 + 0.14 * Math.sin(7 * i + 3 * j));
      const color = new Color(face.hair).multiplyScalar(0.91 + 0.24 * Math.cos(5 * i + j));
      const x = 21 * Math.sin(a) * Math.cos(b),
        y = 35 + 21 * Math.sin(b),
        z = 21 * Math.cos(a) * Math.cos(b) - 1.5;
      s.oval('head', color, [x, y, z], [r, r * 1.1, r * 1.12], [0, a, b], 'matte', 12);
      if (z > 0)
        s.stroke(
          'head',
          strand(face.hair),
          [
            [x - r * 0.72, y, z + r * 0.5, 0.4],
            [x - r * 0.34, y + r * 0.59, z + r * 0.83, 0.84],
            [x + r * 0.35, y + r * 0.35, z + r * 0.96, 0.95],
            [x + r * 0.25, y - r * 0.15, z + r, 0.52],
            [x, y, z + r, 0.06],
          ],
          'matte',
          7,
        );
    }
  }
}

export function twist(s: Sculpt, face: Portrait) {
  comb(s, face, 22, 0, 0.14);
  for (let i = 0; i < 6; i++) {
    s.stroke(
      'head',
      strand(face.hair),
      [
        [16, 42, 11 - i, 1.22],
        [10, 47 + i * 1.41, 14 - i * 2, 3.28],
        [-4, 50 + i * 1.53, 15 - i * 1.76, 3.91],
        [-14, 50 + i, 10 - i * 1.95, 4.39],
        [-19, 43 + i * 0.6, 5 - i * 2.8, 4.23],
        [-14, 35, -13, 1.6],
      ],
      'matte',
      19,
      7,
    );
  }
  for (let i = 0; i < 8; i++)
    s.oval(
      'head',
      new Color(face.hair).multiplyScalar(0.7 + 0.07 * i),
      [4, 35 + i * 2.6, -17],
      [14, 6, 10],
      [0, 0, -0.28],
      'matte',
      18,
    );
  for (let i = 0; i < 3; i++) {
    s.stroke(
      'head',
      0xeab960,
      [
        [13, 45 + i * 2, 14, 0.35],
        [17, 43 + i * 2, 11, 0.57],
        [20, 40 + i * 2, 6, 0.34],
      ],
      'metal',
    );
    s.oval('head', 0xffe6bb, [13, 45 + i * 2, 14], [0.94, 0.94, 0.94], undefined, 'polished', 10);
  }
}
