import { Color, MathUtils, Vector3 } from 'three';
import { profile, type Sculpt, type Paint } from '../sculpt';

const ink = 0x211f31,
  lapel = 0x322f41,
  burgundy = 0x561b25,
  cream = 0xe8cfac,
  gold = 0xe7ae50;
const tweed: Paint = (u, v) => new Color(ink).multiplyScalar(0.94 + 0.091 * Math.sin(u * 134 + v * 212));

function arms(s: Sculpt, d: number) {
  const arm = d > 0 ? 'armL' : 'armR',
    forearm = d > 0 ? 'forearmL' : 'forearmR',
    hand = d > 0 ? 'handL' : 'handR';
  s.stroke(
    [arm, forearm, (p) => MathUtils.smoothstep(p.z, 26, 38)],
    tweed,
    [
      [d * 28, 132, 9, 7],
      [d * 39, 130, 10, 12.64],
      [d * 42.56, 119, 15, 11.88],
      [d * 44.25, 106.42, 31, 11.52],
      [d * 41, 108.1, 42, 10.78],
      [d * 35, 110.84, 56, 9.3],
      [d * 31, 109.93, 65, 9.05],
      [d * 30.86, 109.93, 65.3, 7.01],
    ],
    'matte',
    32,
  );
  s.oval(arm, ink, [d * 38, 129.8, 10.45], [12.77, 12.09, 12.21]);
  s.oval(forearm, cream, [d * 30.7, 109.7, 65.52], [8.2, 7.7, 3.78], [0, -d * 0.34, 0]);
  s.oval(forearm, gold, [d * 37.34, 109, 67.2], [1.2, 1.22, 0.72], undefined, 'metal');
  for (let j = 0; j < 3; j++)
    s.oval(
      forearm,
      0x151426,
      [d * (40.4 + j * 0.7), 109, 62 - j * 2.37],
      [1.12, 1.16, 1.22],
      undefined,
      'polished',
      12,
    );
  s.oval(hand, 0xcd825f, [d * 27.83, 107.61, 71.98], [8.68, 5.33, 8.75], [-0.11, -d * 0.29, 0]);
  for (let i = 0; i < 4; i++) {
    const x = d * (21.76 + i * 3.85),
      z = [77.4, 78, 77.21, 75.13][i];
    s.stroke(
      hand,
      0xd68965,
      [
        [x + d, 109.44, z - 4, 2.46],
        [x, 109.7 + 0.48 * Math.sin(i), z + 0.97, 2.29],
        [x - d * 0.72, 106.09, z + 5.33, 2.02],
        [x - d * 1.28, 103.7, z + 6.11, 1.73],
        [x - d * 1.46, 102.48, z + 6.02, 1.24],
        [x - d * 1.57, 101.78, z + 5.96, 0.1],
      ],
      'matte',
      13,
    );
    s.oval(hand, 0xdf9c81, [x - d * 1.04, 104.59, z + 7.55], [1.11, 1.23, 0.41], [0.22, 0, 0], 'matte', 12);
  }
  s.stroke(hand, 0xe09470, [
    [d * 25, 107, 68, 2.04],
    [d * 20.55, 106, 71, 2.78],
    [d * 16.52, 104.2, 76.3, 2.17],
    [d * 15.32, 103.5, 77.61, 0.03],
  ]);
}

function legs(s: Sculpt, d: number) {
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
function panel(s: Sculpt, d: number, paint: Paint, rows: Section[], curve = 0.011) {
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

function insignia(s: Sculpt) {
  s.oval('chest', gold, [25.5, 122.4, 31.98], [4.03, 4.03, 0.78], [0, 0.48, 0], 'metal');
  s.oval('chest', 0x111932, [25.72, 122.4, 32.42], [3.59, 3.59, 0.64], [0, 0.48, 0]);
  function line(a: number, b: number, c: number, e: number) {
    const pos = (x: number, y: number): [number, number, number, number] => [
      25.99 + x * 0.892,
      122.4 + y,
      33.18 - x * 0.47,
      0.162,
    ];
    s.stroke('chest', gold, [pos(a, b), pos(c, e)], 'metal', 6);
  }
  line(-2.22, 0.91, 0, 2.08);
  line(0, 2.08, 2.22, 0.91);
  for (const y of [-1.81, -1.25, 0.91]) line(-2.22, y, 2.22, y);
  for (const x of [-1.61, -0.54, 0.54, 1.61]) line(x, -1.12, x, 0.56);
}

export function tailoring(s: Sculpt) {
  s.oval('neck', 0xb97152, [0, 140, 11], [13.4, 10.51, 12.81]);
  s.surface(
    ['spine', 'chest', (p) => MathUtils.smoothstep(p.y, 79, 102)],
    tweed,
    54,
    35,
    profile([
      [58, 21, 10, 4],
      [63, 32.35, 18, 8],
      [78, 36, 22, 10],
      [101, 43.41, 23.45, 10],
      [123, 45.5, 22, 9],
      [136.38, 44, 18, 9],
      [141, 31, 14, 10],
      [145, 12, 11, 10],
    ]),
  );
  s.surface(
    'chest',
    burgundy,
    60,
    32,
    profile([
      [69, 16, 4, 26],
      [85, 24, 6, 29.4],
      [113, 21, 6, 29.43],
      [132, 14, 6.1, 28],
      [139, 13, 5, 25],
    ]),
  );
  s.oval('chest', cream, [0, 131, 29.72], [12.66, 11.78, 5.46]);
  s.oval('chest', 0x471222, [0, 134.62, 35.08], [3.82, 3.08, 2.46]);
  s.surface(
    'chest',
    0x541726,
    22,
    18,
    profile([
      [112, 0.02, 0.04, 36.12],
      [121, 6, 2.71, 36.38],
      [128, 4.28, 1.83, 35.88],
      [132.72, 2.33, 1.18, 35.07],
    ]),
  );
  for (const d of [-1, 1]) {
    legs(s, d);
    arms(s, d);
    panel(s, d, cream, [
      [128, 8.94, 9.45, 36.07],
      [135, 3.3, 14, 36.26],
      [140.62, 0, 14.58, 32.96],
      [144, 11, 14, 28.56],
    ]);
    panel(s, d, burgundy, [
      [111, 0, 2, 36.56],
      [117, 2.66, 9, 38.56],
      [122, 7.21, 16, 37.57],
      [135, 14.38, 16, 34.12],
    ]);
    panel(s, d, lapel, [
      [79, 14.56, 16.54, 35.41],
      [96, 14, 24, 37.04],
      [121.54, 15.72, 33.48, 38.02],
      [127, 15.56, 25.15, 37.39],
      [139, 14.06, 18, 32.92],
      [141, 13.32, 14, 30.55],
    ]);
    panel(s, d, 0x2b2839, [
      [124, 17, 19.24, 36.87],
      [129.96, 16, 30.82, 38.77],
      [145.37, 13.55, 14.32, 31],
    ]);
    s.stroke('chest', 0x191726, [
      [d * 14, 139.1, 29, 0.29],
      [d * 15.9, 122, 34.47, 0.23],
      [d * 14.25, 96, 34.77, 0.25],
      [d * 15, 79, 32.94, 0.16],
    ]);
  }
  // Watch chain and handkerchief.
  s.stroke(
    'chest',
    gold,
    [
      [2.1, 92.34, 36.22, 0.29],
      [8, 87, 36, 0.27],
      [13, 86.55, 35.61, 0.26],
      [18.5, 94.78, 33.76, 0.29],
    ],
    'metal',
  );
  for (let i = 0; i < 4; i++) {
    s.oval('chest', gold, [1.4, 108 - i * 7.77, 35.89], [1.33, 1.34, 0.84], undefined, 'metal', 16);
  }
  panel(s, 1, 0x963631, [
    [109.4, 24.5, 34.41, 37.78],
    [115.8, 26.69, 32.7, 37.98],
    [118.06, 28.71, 29.35, 37.84],
  ]);
  panel(s, 1, ink, [
    [108.83, 23, 35.33, 38.48],
    [111.93, 23, 35.33, 38.41],
  ]);
  insignia(s);
}
