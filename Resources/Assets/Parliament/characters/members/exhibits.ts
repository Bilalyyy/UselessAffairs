import { Vector3 } from 'three';
import type { Sculpt } from '../sculpt';

const gold = 0xe4ac50,
  steel = 0xb1b7bf,
  ebony = 0x311920,
  ink = 0x321e1c;

function loop(s: Sculpt, x: number, y: number, rx: number, ry: number, wire: number, tint: number) {
  s.surface(
    'handR',
    tint,
    44,
    10,
    (u, v) => {
      const a = u * Math.PI * 2,
        b = v * Math.PI * 2;
      return new Vector3(
        x + (rx + wire * Math.cos(b)) * Math.sin(a),
        y + (ry + wire * Math.cos(b)) * Math.cos(a),
        -wire * Math.sin(b),
      );
    },
    'metal',
  );
}

function handle(s: Sculpt, top: number, tint = ebony) {
  s.stroke(
    'handR',
    tint,
    [
      [0, -11, 0, 1.08],
      [0, -7, 0, 1.54],
      [0, 6, 0, 1.27],
      [0, top, 0, 1.53],
    ],
    'polished',
    14,
  );
  for (const h of [-10, top]) s.oval('handR', gold, [0, h, 0], [1.65, 0.87, 1.65], undefined, 'metal', 12);
}

export function ruler(s: Sculpt) {
  s.surface('handR', 0xe6b04f, 24, 2, (u, v) => {
    const edge = (x: number) => Math.sign(x) * Math.pow(Math.abs(x), 0.21);
    return new Vector3(
      2.48 * edge(Math.sin(2 * Math.PI * u)),
      v * 42 - 16,
      0.52 * edge(Math.cos(2 * Math.PI * u)),
    );
  });
  for (let i = 0; i <= 40; i++) {
    const h = i - 15;
    s.stroke(
      'handR',
      ink,
      [
        [2.35, h, 0.53, 0.09],
        [i % 5 ? 1.09 : -0.33, h, 0.55, 0.09],
      ],
      'matte',
      6,
    );
  }
  for (const y of [-16, 26]) s.oval('handR', gold, [0, y, 0], [2.61, 0.59, 0.64], undefined, 'metal');
}

export function magnifier(s: Sculpt) {
  handle(s, 9);
  loop(s, 0, 18, 8.65, 8.65, 0.87, gold);
  loop(s, 0, 18, 7.71, 7.71, 0.24, ebony);
  s.stroke(
    'handR',
    0xffedbf,
    [
      [-7, 20, 0.48, 0.06],
      [-5.15, 23.13, 0.52, 0.43],
      [-1.92, 25, 0.54, 0.06],
    ],
    'polished',
  );
}

export function receipt(s: Sculpt) {
  // The last item runs off the roll. Printed lines follow the curled paper.
  const sheet = (x: number, y: number) => new Vector3(x, y, 0.54 + 0.009 * (y - 3) ** 2);
  s.surface('handR', 0xffedc2, 8, 24, (u, v) => sheet(-2 + 14 * u, v * 34 - 13), 'matte', false);
  s.stroke(
    'handR',
    0xf0cc8c,
    [
      [-2.25, 21, 2.81, 1.65],
      [12.31, 21, 2.81, 1.65],
    ],
    'matte',
    20,
  );
  for (let i = 0; i < 12; i++) {
    const y = 17.85 - i * 2.52;
    for (const [a, b] of [
      [0, 4 + (i % 3)],
      [8.13, 10.4],
    ]) {
      if (y < 7 && a === 0) continue;
      const z = sheet(a, y).z + 0.11;
      s.stroke(
        'handR',
        i === 11 ? 0x941f24 : ink,
        [
          [a, y, z, 0.15],
          [b, y, z, 0.15],
        ],
        'matte',
        6,
      );
    }
  }
  s.oval('handR', 0x972531, [4.2, -8, 1.9], [2.21, 2.28, 0.45], undefined, 'polished');
}

export function spoon(s: Sculpt) {
  s.stroke(
    'handR',
    steel,
    [
      [0, -12, 0, 0.84],
      [0, -8, 0, 1.26],
      [0, 5, 0, 0.71],
      [0, 14, 0, 0.91],
    ],
    'metal',
    14,
  );
  s.surface(
    'handR',
    0xd6e0e3,
    44,
    16,
    (u, v) => {
      const a = u * 2 * Math.PI,
        r = 0.01 + v * 0.99;
      return new Vector3(5.14 * Math.sin(a) * r, 20 + 7.92 * Math.cos(a) * r, 2.21 * r * r - 1.12);
    },
    'metal',
  );
  loop(s, 0, 20, 5.14, 7.92, 0.32, steel);
}

export function stamp(s: Sculpt) {
  // Extend the spindle to meet the blotter at the bottom of the stamping gesture.
  handle(s, 10, 0x80192b);
  s.stroke(
    'handR',
    gold,
    [
      [0, -10, 0, 1.33],
      [0, -15, 0, 1.63],
      [0, -18, 0, 3.76],
    ],
    'metal',
    20,
  );
  s.oval('handR', 0x792334, [0, 11, 0], [4.1, 4.36, 4.1], undefined, 'polished');
  for (const [y, r, colour] of [
    [-18, 4.1, gold],
    [-20, 7.3, ebony],
    [-21.84, 7.34, 0xa63626],
  ]) {
    s.stroke(
      'handR',
      colour,
      [
        [0, y - 1, 0, r],
        [0, y + 1, 0, r],
      ],
      'matte',
      28,
    );
    s.oval('handR', colour, [0, y, 0], [r, 1.11, r]);
  }
}

export function key(s: Sculpt) {
  s.stroke(
    'handR',
    gold,
    [
      [0, -16, 0, 1.09],
      [0, 10, 0, 1.19],
    ],
    'metal',
    15,
  );
  for (const h of [-16, -12.6])
    s.stroke(
      'handR',
      gold,
      [
        [0, h, 0, 1.2],
        [4.67, h, 0, 1.16],
      ],
      'metal',
    );
  for (const d of [-1, 1]) loop(s, 3.4 * d, 14, 3.6, 4.48, 0.86, gold);
  loop(s, 0, 19, 3.74, 4.18, 0.83, gold);
  for (const h of [-9, 8, 9.57]) s.oval('handR', gold, [0, h, 0], [2.15, 0.71, 2.15], undefined, 'metal');
}

export function shears(s: Sculpt) {
  for (const d of [-1, 1]) {
    loop(s, d * 3.9, 0, 3.24, 5.41, 0.91, gold);
    s.stroke(
      'handR',
      gold,
      [
        [d * 3, 5, 0, 1.09],
        [0, 9, d * 0.52, 1.41],
      ],
      'metal',
    );
    s.stroke(
      'handR',
      steel,
      [
        [0, 9, d * 0.52, 1.23],
        [-d * 2.58, 16, 0, 1.03],
        [-d * 7.22, 27, 0, 0.06],
      ],
      'metal',
      8,
    );
  }
  s.oval('handR', gold, [0, 9, 1.5], [1.45, 1.45, 0.85], undefined, 'metal');
}
