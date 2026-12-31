import { Color, MathUtils, Vector3 } from 'three';
import { profile, type Sculpt, type Paint } from '../sculpt';

const skin = 0xd78a70;
const brass = 0xd59139;
const ivory = 0xfff3db;
const fur: Paint = (u, v) =>
  new Color(0xfff7ef).multiplyScalar(0.69 + 0.22 * Math.cos(u * 44 + v * 0.5) + 0.06 * v);
const pi = Math.PI;
const bell = (x: number, width: number) => Math.exp(-((x / width) ** 2));

function face(s: Sculpt) {
  const skull = profile([
    [0, 0.1, 0.1, 6],
    [1.5, 9, 10, 6],
    [5, 16, 15, 4.8],
    [10, 20, 18, 3],
    [18, 21.2, 18.8, 2.1],
    [25, 20, 19.5, 1],
    [32, 19.5, 19.3, 0],
    [39, 18.8, 19.2, 0],
    [45, 17, 17.9, 0],
    [50, 13.2, 14.1, 0],
    [53, 8.4, 9.2, 0],
    [54.7, 3.3, 3.7, 0],
    [55, 0.06, 0.06, 0],
  ]);
  const tint: Paint = (_u, _v, p) => {
    const x = Math.abs(p.x),
      y = p.y;
    const c = new Color(skin);
    if (p.z < 0) return c;
    const cheek = bell(x - 13, 5) * bell(y - 23, 5.8);
    const socket = bell(x - 8, 6) * bell(y - 32, 5.2);
    const stubble = bell(y - 8, 6) * bell(x, 19);
    return c
      .lerp(new Color(0xdc624f), cheek * 0.67)
      .lerp(new Color(0x996d65), 0.29 * stubble)
      .multiplyScalar(
        1 -
          0.56 * socket -
          0.6 * bell(y - 19, 4) * bell(x, 13) -
          0.58 * bell(y - 1, 3) -
          0.23 * bell(y - 4, 1.2) * bell(x, 9),
      );
  };
  const chin = (p: Vector3) =>
    (1 - MathUtils.smoothstep(p.y, 150, 156)) * MathUtils.smoothstep(p.z, 14, 29) * 0.65;
  s.surface(['head', 'jaw', chin], tint, 112, 100, (u, v) => {
    const p = skull(u, v),
      x = Math.abs(p.x),
      y = p.y;
    if (p.z > 0) {
      p.z +=
        2.1 * bell(x - 12, 5) * bell(y - 23, 5) -
        1.42 * bell(x - 8, 5) * bell(y - 32, 3.5) +
        3.05 * bell(x, 8) * bell(y - 7.4, 3.33) -
        1.12 * bell(y - 4, 1.1) * bell(x, 9) -
        0.91 * bell(y - 11.9, 1.2) * bell(x, 6) +
        1.48 * bell(x - 7, 5.4) * bell(y - 37, 3);
      for (const crease of [42, 45]) p.z -= 0.54 * bell(y - crease + 0.012 * x * x, 0.47) * bell(x, 9);
      p.z -= 1.01 * bell(x - 2.2 - (y - 38) * 0.14, 0.51) * bell(y - 38, 3.6);
      p.z -= 0.84 * bell(x - 10 + (y - 20) * 0.53, 0.88) * bell(y - 21, 5);
    }
    return p;
  });
  // Recess the lips below the overhanging moustache.
  s.oval(['head', 'jaw', () => 0.44], 0x38131a, [0, 14.5, 21.45], [5.41, 1.08, 1.04]);
  s.oval('jaw', 0xa85249, [0, 13.99, 21.95], [4.85, 0.79, 1.08]);
  s.oval('head', 0xe28567, [0, 28.95, 21], [3.7, 7.3, 3.6], [0.38, 0, 0]);
  s.oval(
    'head',
    (_u, _v, p) => new Color(0xc36c55).lerp(new Color(0xe98870), Math.max(0, (p.z - 22) / 7)),
    [0, 27.2, 24.3],
    [4.55, 5.27, 5.63],
    [0, 0, 0],
    'matte',
    36,
  );
  for (const d of [-1, 1]) {
    s.oval('head', 0xdc856a, [d * 3.93, 25.6, 22.98], [2.4, 2.1, 2.97]);
    s.oval('head', 0x602b25, [d * 3.82, 24.66, 25.28], [1.53, 0.8, 0.84], [0, 0, -d * 0.34]);
    s.oval('head', 0xe18a6d, [d * 20.4, 24.9, 0.4], [4.25, 6.8, 3.18], [0, 0, -d * 0.22]);
    s.oval('head', 0xb55c47, [d * 21.2, 25.65, 2.67], [2.89, 4.78, 1.1], [0, 0, -d * 0.23]);
    s.stroke('head', skin, [
      [d * 19, 26, 4, 0.36],
      [d * 21, 30.7, 3.34, 0.96],
      [d * 24, 28.9, 2.7, 0.95],
      [d * 23, 22.6, 2.61, 0.62],
      [d * 21, 21, 3, 0.12],
    ]);
    s.oval('head', skin, [d * 20, 23, 3.36], [1.41, 1.99, 1.05]);
  }
}

function eyes(s: Sculpt, d: number) {
  const x = 8 * d,
    y = 32,
    z = 18.4;
  const eye = [x, y, z] as [number, number, number];
  s.oval('head', 0xffeed5, eye, [5.29, 4.66, 4.54]);
  s.oval('head', 0x382e29, [x - 0.49 * d, y, 22.67], [2.26, 2.23, 0.54], undefined, 'polished');
  s.oval('head', 0x4d7179, [x - 0.49 * d, y, 22.85], [1.99, 1.98, 0.46], undefined, 'polished');
  s.oval('head', 0x171a22, [x - 0.49 * d, y, 23.16], [1.17, 1.27, 0.28], undefined, 'polished');
  s.oval('head', 0xffffff, [x - 0.49 * d - 0.57, y + 0.47, 23.42], [0.275, 0.267, 0.109]);
  // The upper lid rotates about the optical centre, covering the iris on a blink.
  for (const upper of [true, false]) {
    const joint = upper ? (d > 0 ? 'eyelidL' : 'eyelidR') : 'head';
    s.surface(
      joint,
      (_u, v) => new Color(upper ? 0xd88c69 : 0xe6977c).multiplyScalar(0.57 + 0.39 * Math.sin(v * pi)),
      48,
      15,
      (u, v) => {
        const angle = (u - 0.5) * pi * 1.2 * (upper ? 1 : -1);
        const start = (upper ? 0.156 : -0.28) * Math.cos(angle);
        const a = start + ((upper ? 1 : -1) * (pi / 2 - 0.005) - start) * v;
        return new Vector3(
          x + 5.81 * Math.sin(angle) * Math.cos(a),
          y + 5.12 * Math.sin(a),
          z + 5.58 * Math.cos(a) * Math.cos(angle),
        );
      },
      'matte',
      false,
    );
  }
  s.stroke('head', 0xaf624c, [
    [d * 3.3, 30, 21, 0.06],
    [d * 6.9, 28.5, 22.38, 0.25],
    [d * 10, 28.9, 21.88, 0.22],
    [d * 13, 30, 18, 0.03],
  ]);
  // Round wire rims and temples, open lenses keep the pupils legible in shadow.
  s.surface(
    'head',
    brass,
    68,
    9,
    (u, v) => {
      const angle = u * pi * 2,
        r = 5.94 + 0.32 * Math.cos(v * 2 * pi);
      return new Vector3(
        d * 8.93 + r * Math.sin(angle),
        31.32 + r * Math.cos(angle),
        25.23 - 0.34 * Math.sin(v * 2 * pi) - d * 0.53 * Math.sin(angle),
      );
    },
    'metal',
  );
  s.stroke(
    'head',
    brass,
    [
      [d * 14.7, 31.6, 24.7, 0.4],
      [d * 16.27, 31.81, 23.41, 0.37],
      [d * 19.92, 31.38, 9, 0.23],
      [d * 21.45, 30, 0, 0.28],
      [d * 21, 27, -3, 0.22],
    ],
    'metal',
  );
  s.oval('head', brass, [d * 15.1, 31.51, 24.56], [0.89, 0.51, 0.52], undefined, 'metal');
}

function hair(s: Sculpt, d: number) {
  s.oval('head', 0xe5d5bf, [d * 18, 32.82, -1.62], [5.51, 9.51, 11.75], [0, 0, d * 0.39]);
  for (let i = 0; i < 8; i++) {
    const y = 40 - i * 1.57;
    s.stroke(
      'head',
      fur,
      [
        [d * 14.92, y, 6 - i * 0.45, 0.38],
        [d * 18.34, y - 0.22, 7 - i * 0.71, 2.64],
        [d * 21.5, y - 1.68, 4 - i * 0.68, 2.33],
        [d * (22.4 + i * 0.48 + Math.sin(i)), y - 2.2, -1 - i * 0.4, 1.76],
        [d * (21 + i * 0.74), y + 0.55, -6 - i * 0.4, 0.05],
      ],
      'matte',
      18,
      7,
    );
  }
  s.stroke('head', ivory, [
    [d * 18.4, 35, 9, 1.42],
    [d * 19.76, 29, 6.2, 1.34],
    [d * 19.33, 23.63, 5.81, 0.15],
  ]);
  for (let i = 0; i < 5; i++) {
    const y = i * 0.68;
    s.stroke(
      'head',
      fur,
      [
        [d * 2.26, 36.64, 20.1, 0.22],
        [d * 4.85, 37.2 + y * 0.48, 21.43, 1.09],
        [d * 9.47, 38.43 + y, 19.04, 1.12],
        [d * 13.84, 38.44 + y * 0.48, 15.13, 0.91],
        [d * 17, 37.6 + y * 0.21, 11, 0.04],
      ],
      'matte',
      13,
      5,
    );
  }
  // Two swept lobes with individual locks that taper back upwards at the tips.
  const path = (a: number, b: number): [number, number, number, number][] => [
    [d * 0.26, 21.63 + a * 0.39, 23.64 + b, 1.25],
    [d * 4.18, 20.33 + a * 0.89, 23.35 + b, 3.07],
    [d * 9.52, 16.81 + a, 22.12 + b, 3.2],
    [d * 15.77, 11.53 + a, 19.48 + b, 2.87],
    [d * 20.56, 10.41 + a * 0.79, 17.77 + b, 2.28],
    [d * (24.31 - a * 0.46), 14.08 + a * 0.42, 17.4 + b * 0.8, 1.29],
    [d * (24.48 - a * 0.23), 18.08, 18.64 + b * 0.57, 0.58],
    [d * 22.37, 19.82 + a * 0.32, 19.62 + b * 0.5, 0.025],
  ];
  const centre = path(0, 0);
  centre.forEach((p) => (p[3] *= 1.39));
  s.stroke('head', 0xd6bda5, centre, 'matte', 32, 11);
  for (let i = 0; i < 10; i++) {
    const angle = (2 * pi * i) / 10;
    const strand = path(3.74 * Math.cos(angle), 3.39 * Math.sin(angle));
    strand.forEach((p, j) => {
      p[3] *= 0.54;
      p[1] += 0.26 * Math.sin(i * 13 + j);
    });
    s.stroke('head', fur, strand, 'matte', 11, 5);
  }
}

export function portrait(s: Sculpt) {
  s.offset.set(0, 140, 12);
  face(s);
  for (const d of [-1, 1]) {
    eyes(s, d);
    hair(s, d);
  }
  s.stroke(
    'head',
    brass,
    [
      [-3.34, 32.6, 25.72, 0.37],
      [-2.13, 34.32, 26, 0.39],
      [0, 34.71, 26.24, 0.37],
      [2.13, 34.32, 26, 0.39],
      [3.34, 32.6, 25.72, 0.37],
    ],
    'metal',
  );
  s.offset.set(0, 0, 0);
}
