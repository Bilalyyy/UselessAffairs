import { Vector3 } from 'three';
import type { Sculpt, Paint } from './sculpt';

export function legs(s: Sculpt, d: number, ink: number) {
  const thigh = d > 0 ? 'thighL' : 'thighR',
    shin = d > 0 ? 'shinL' : 'shinR',
    foot = d > 0 ? 'footL' : 'footR';
  s.oval(thigh, ink, [d * 14, 68, 22], [12.37, 10.76, 24.46], [0.213, 0, 0]);
  s.oval(shin, ink, [d * 15, 57, 39], [9.96, 11, 10.01]);
  s.stroke(shin, ink, [
    [d * 15, 59, 39, 9.96],
    [d * 15, 31, 35, 8.5],
    [d * 15, 10, 33, 7.64],
  ]);
  s.oval(foot, 0x241924, [d * 15, 7.4, 36], [8, 7.21, 13.77], undefined, 'polished');
  s.oval(foot, 0x120f15, [d * 15, 2.6, 36], [8.32, 2.57, 14.27]);
}

// Graded panels follow the volume of the jacket rather than lying on flat planes.
type Section = [height: number, left: number, right: number, depth: number];
export function panel(s: Sculpt, d: number, paint: Paint, rows: Section[], curve = 0.011) {
  s.surface(
    'chest',
    paint,
    16,
    rows.length - 1,
    (u, v) => {
      const [y, a, b, z] = rows[Math.round(v * (rows.length - 1))];
      const x = a + (b - a) * (d > 0 ? u : 1 - u);
      return new Vector3(d * x, y, z - curve * x * x + Math.sin(u * Math.PI) * 0.47);
    },
    'matte',
    false,
  );
}

export function insignia(s: Sculpt, centreX: number, centreY: number, z: number) {
  const gold = 0xe7ae50;
  s.oval('chest', gold, [centreX, centreY, z], [4.03, 4.03, 0.78], [0, 0.48, 0], 'metal');
  s.oval('chest', 0x111932, [centreX + 0.22, centreY, z + 0.44], [3.59, 3.59, 0.64], [0, 0.48, 0]);
  function line(a: number, b: number, c: number, e: number) {
    const pos = (x: number, y: number): [number, number, number, number] => [
      centreX + 0.49 + x * 0.892,
      centreY + y,
      z + 1.2 - x * 0.47,
      0.162,
    ];
    s.stroke('chest', gold, [pos(a, b), pos(c, e)], 'metal', 6);
  }
  line(-2.22, 0.91, 0, 2.08);
  line(0, 2.08, 2.22, 0.91);
  for (const y of [-1.81, -1.25, 0.91]) line(-2.22, y, 2.22, y);
  for (const x of [-1.61, -0.54, 0.54, 1.61]) line(x, -1.12, x, 0.56);
}

// The right hand holds an exhibit. The left rests above the blotter.
// Keep accessories on hand joints so they follow the same performance.
export function restingHand(s: Sculpt, x: number, ring: boolean, skin = 0xe1a07e, nail = 0xd98673) {
  s.oval('handL', skin, [x, 98, 65], [8.1, 4.61, 9.12], [-0.07, -0.68, 0]);
  for (let i = 0; i < 4; i++) {
    const a = x - 4.5 + i * 3.2,
      z = 66.7 + i * 1.43;
    s.stroke(
      'handL',
      skin,
      [
        [a + 1.2, 99.41, z - 4, 1.7],
        [a, 99.63, z, 1.87],
        [a - 4.74, 98.4, z + 3.26, 1.79],
        [a - 7.4, 95.74, z + 4.07, 1.63],
        [a - 8.17, 94.52, z + 4.12, 1.48],
        [a - 8.43, 93.48, z + 4.13, 1.05],
        [a - 8.49, 93.05, z + 4.13, 0.05],
      ],
      'matte',
      11,
    );
    s.oval(
      'handL',
      nail,
      [a - 7.74, 96.27, z + 5.48],
      [0.93, 1.18, 0.39],
      [0.22, 0.02, -0.54],
      'polished',
      10,
    );
  }
  s.stroke('handL', skin, [
    [x - 3, 98, 62, 1.85],
    [x - 7, 97.34, 61, 2.27],
    [x - 11, 95.67, 63, 1.73],
    [x - 12.2, 94.21, 64, 0.08],
  ]);
  if (ring) {
    s.oval('handL', 0xf3b654, [x - 1.7, 99.4, 73.5], [1.93, 1.6, 1.49], undefined, 'metal');
    s.oval('handL', 0x9a1329, [x - 1.8, 100.39, 74.19], [1.45, 1.21, 1.11], undefined, 'polished');
  }
}

export function grip(s: Sculpt, x: number, y: number, z: number, skin = 0xe19a77, nail = 0xe3a090) {
  s.oval('handR', skin, [x - 4, y, z - 2.7], [6.14, 7.36, 5.44], [0, 0.21, -0.29]);
  s.stroke('handR', skin, [
    [x - 3, y - 2, z - 4, 2.6],
    [x + 1.5, y - 3, z - 3.6, 2.56],
    [x + 3.13, y + 0.22, z - 1, 1.91],
    [x + 2.81, y + 2.96, z + 0.13, 0.16],
  ]);
  for (let i = 0; i < 4; i++) {
    const h = y + 4.95 - i * 3.08,
      end = x + 1.93 - i * 0.71;
    s.stroke(
      'handR',
      skin,
      [
        [x - 7, h - 0.71, z - 3.07, 1.82],
        [x - 6.41, h + 0.3, z + 1.5, 2.01],
        [x - 3.45, h + 0.79, z + 3.98, 1.82],
        [end - 0.77, h - 0.12, z + 3.14, 1.66],
        [end + 0.31, h - 0.94, z + 1.82, 1.21],
        [end + 0.47, h - 1, z + 1.21, 0.05],
      ],
      'matte',
      12,
    );
    s.oval(
      'handR',
      nail,
      [end - 0.92, h, z + 4.46],
      [1.21, 0.99, 0.34],
      [-0.05, 0.52, -0.29],
      'polished',
      10,
    );
  }
}
