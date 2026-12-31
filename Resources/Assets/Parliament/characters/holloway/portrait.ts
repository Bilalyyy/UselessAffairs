import { Color, Vector3 } from 'three';
import { bell, complexion, ear, eye, jawBlend, lips } from '../features';
import { profile, type Paint, type Sculpt } from '../sculpt';

const copper: Paint = (u, v) => new Color(0xc45a28).multiplyScalar(0.77 + 0.22 * Math.cos(u * 44 + v * 3));

function coiffure(s: Sculpt) {
  s.oval('head', 0x7e2f14, [0, 35, -6.3], [23.15, 19.34, 17.9]);
  s.oval('head', 0x812f19, [0, 25, -15.8], [24.8, 13.55, 10.7]);
  for (const d of [-1, 1]) {
    // Finger waves over the temple roll into a low copper chignon.
    for (let i = 0; i < 5; i++) {
      const step = i * 1.41;
      s.stroke(
        'head',
        copper,
        [
          [d * (4 + step), 50 - step, 8, 2.5],
          [d * (13 + step), 50.8 - step, 11.75 - step, 4.5],
          [d * (19 + step * 0.51), 42.5 - step, 8.81 - step, 4.17],
          [d * (22.52 + step * 0.29), 39.64 - step, 2.81 - step, 4.11],
          [d * 23, 34.47 - step, -8.3, 4.9],
          [d * 22, 27 - step, -15, 4.38],
          [d * 15, 20 - step * 0.3, -21, 2.99],
          [d * 4, 22, -23, 0.22],
        ],
        'matte',
        20,
        7,
      );
    }
    for (let i = 0; i < 3; i++) {
      s.stroke(
        'head',
        copper,
        [
          [d * 18, 34, -6, 2.4],
          [d * (23 + i), 31 - i, -10, 4.16],
          [d * (24 + i), 22 - i, -13, 4.63],
          [d * 17, 18 + i, -18, 3.31],
          [d * 9, 21, -19, 0.55],
        ],
        'matte',
        18,
        6,
      );
    }
  }
  for (let i = 0; i < 5; i++) {
    s.stroke(
      'head',
      copper,
      [
        [12, 45, 11, 1.23],
        [8, 49.2 + i * 0.8, 12.5 - i, 2.81],
        [-1, 50.6 + i, 14 - i, 3.15],
        [-10, 46 + i * 1.4, 14.1 - i, 3.27],
        [-17, 44 + i * 0.76, 11.15 - i, 2.77],
        [-21, 42, 4, 0.25],
      ],
      'matte',
      21,
      8,
    );
  }
}

function spectacles(s: Sculpt, d: number) {
  const gold = 0xecaa42;
  s.surface(
    'head',
    gold,
    48,
    8,
    (u, v) => {
      const a = u * 2 * Math.PI,
        b = v * 2 * Math.PI;
      const r = 0.27 * Math.cos(b);
      return new Vector3(
        8.84 * d + (5.67 + r) * Math.sin(a),
        26.99 + (3.32 + r) * Math.cos(a) + 0.52 * d * Math.sin(a),
        25.6 - 0.22 * d * Math.sin(a) - 0.27 * Math.sin(b),
      );
    },
    'metal',
  );
  s.stroke(
    'head',
    gold,
    [
      [d * 14.44, 27.69, 25.45, 0.4],
      [d * 16.79, 28.92, 23.78, 0.34],
      [d * 21.41, 31.36, 10, 0.23],
      [d * 22.1, 30.2, 0, 0.28],
    ],
    'metal',
  );
}

export function portrait(s: Sculpt) {
  s.offset.set(0, 140, 12);
  const skull = profile([
    [0.1, 0.1, 0.1, 8],
    [2, 12, 13, 6],
    [7, 19, 17, 4],
    [14, 22, 18.24, 3.4],
    [23, 22.2, 19.18, 2.1],
    [32, 19.4, 19.32, 0],
    [40, 19, 18.58, 0],
    [47, 16, 16, 0],
    [52, 9.23, 10, 0],
    [53.6, 0.06, 0.06, 0],
  ]);
  s.surface(['head', 'jaw', jawBlend], complexion(0xe79b7e), 100, 76, (u, v) => {
    const p = skull(u, v),
      x = Math.abs(p.x),
      y = p.y;
    if (p.z > 0) {
      p.z +=
        3.1 * bell(x - 12.1, 6) * bell(y - 23, 5.82) +
        2.75 * bell(x - 8, 6) * bell(y - 30.52, 4.65) +
        2.46 * bell(x, 7) * bell(y - 8, 3.77) -
        1.41 * bell(x, 5) * bell(y - 11, 1.1) +
        1.53 * bell(x - 7, 6) * bell(y - 37, 3.37) +
        4.29 * bell(x, 3.23) * bell(y - 29, 6.45) -
        0.85 * bell(x - 7.6 + (y - 20) * 0.36, 1.11) * bell(y - 21, 4.86);
    }
    return p;
  });
  s.oval('head', 0xe08268, [0, 25.71, 24.67], [3.64, 2.98, 3.73]);
  for (const d of [-1, 1]) {
    s.oval('head', 0xd8795f, [d * 3.23, 24.85, 22.72], [2.04, 1.95, 2.75]);
    s.oval('head', 0x703325, [d * 2.68, 24.31, 25.26], [1.23, 0.59, 0.79], [0, 0, d * 0.32]);
    ear(s, d, 21.06, false);
    eye(s, d, 0x6d491e, 0xd88e6c, 0.69);
    s.stroke(
      'head',
      0x672918,
      [
        [d * 2.36, 35.94, 20.82, 0.18],
        [d * 4.6, 36.8, 21.25, 0.83],
        [d * 9.4, 39.41, 18.58, 1.08],
        [d * 13.03, 39.4, 15.52, 0.68],
        [d * 16, 37, 12.5, 0.06],
      ],
      'matte',
      13,
      4,
    );
    spectacles(s, d);
  }
  s.stroke(
    'head',
    0xecaa42,
    [
      [-3.53, 27.84, 25.93, 0.29],
      [-2.1, 29.42, 26, 0.33],
      [0, 29.67, 26.13, 0.31],
      [2.1, 29.42, 26, 0.33],
      [3.53, 27.84, 25.93, 0.29],
    ],
    'metal',
  );
  lips(s, 22.63, 5.51, 0.46, 1.14);
  coiffure(s);
  s.offset.set(0, 0, 0);
}
