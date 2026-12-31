import { Color, MathUtils, Vector3 } from 'three';
import { Sculpt, profile, type Paint } from '../sculpt';
import { grip, insignia, legs, panel, restingHand } from '../tailoring';
import { portrait } from './portrait';

const gold = 0xf4b64e;
const cream = 0xffebcd;
const wool: Paint = (_u, _v, p) => {
  const stripe = (t: number) => Math.pow(Math.abs(Math.cos((t * Math.PI) / 7.4)), 28);
  return new Color(0x632435).lerp(
    new Color(0xb57b54),
    0.13 * (stripe(p.x + 0.18 * p.z) + stripe(p.y + 0.21 * p.z)),
  );
};

function protractor(s: Sculpt) {
  // Brass half-circle with a pierced centre, radial graduations and index.
  const x = -15,
    y = 119,
    z = 64;
  const at = (a: number, r: number, h: number) => new Vector3(x + r * Math.cos(a), y + r * Math.sin(a), z + h);
  s.surface(
    'handR',
    0xe59d3e,
    72,
    12,
    (u, v) => {
      const a = u * Math.PI,
        b = v * Math.PI * 2;
      return at(
        a,
        12.37 + 2.11 * Math.sign(Math.cos(b)) * Math.pow(Math.abs(Math.cos(b)), 0.31),
        0.43 * Math.sin(b),
      );
    },
    'matte',
    false,
  );
  for (let i = 0; i <= 36; i++) {
    const a = (i * Math.PI) / 36;
    const inner = i % 6 === 0 ? 0 : i % 2 === 0 ? 11.76 : 12.91;
    const a0 = at(a, inner, 0.48),
      a1 = at(a, 14.32, 0.48);
    const r = i % 6 === 0 ? 0.18 : 0.108;
    s.stroke(
      'handR',
      i % 6 === 0 ? gold : 0x341318,
      [
        [a0.x, a0.y, a0.z, r],
        [a1.x, a1.y, a1.z, r],
      ],
      'metal',
      6,
    );
  }
  s.stroke(
    'handR',
    gold,
    [
      [x - 14.5, y, z, 0.81],
      [x + 14.5, y, z, 0.81],
    ],
    'metal',
  );
  s.oval('handR', gold, [x, y, z + 0.24], [1.82, 1.86, 0.94], undefined, 'metal');
  s.oval('handR', 0x5a2628, [x, y, z + 1.05], [0.56, 0.56, 0.29]);
}

function suit(s: Sculpt) {
  s.oval('neck', 0xc4775c, [0, 141, 12], [15.36, 13, 13]);
  s.surface(
    ['spine', 'chest', (p) => MathUtils.smoothstep(p.y, 82, 108)],
    wool,
    100,
    58,
    profile([
      [59, 24, 14, 4],
      [73, 36, 22, 9],
      [98, 41, 24, 10],
      [117, 43, 24.86, 9],
      [132, 42, 20, 8],
      [139, 35, 16, 9],
      [144, 14, 13, 10],
    ]),
    'check',
  );
  s.oval('chest', cream, [0, 127, 30], [12.3, 16.82, 5.25]);
  for (const d of [-1, 1]) {
    legs(s, d, 0x481728);
    const arm = d > 0 ? 'armL' : 'armR',
      forearm = d > 0 ? 'forearmL' : 'forearmR';
    const cuff: [number, number, number, number][] =
      d > 0
        ? [
            [41, 101.12, 47, 9.71],
            [30, 100.66, 58, 8.49],
            [29.8, 100.66, 58.2, 6.21],
          ]
        : [
            [-44, 104, 45, 10],
            [-38.84, 110.15, 56, 8.69],
            [-38.72, 110.23, 56.27, 6.5],
          ];
    s.oval(arm, wool, [d * 37, 126.71, 9.1], [12.16, 12.86, 12.71], undefined, 'check');
    s.stroke(
      [arm, forearm, (p) => MathUtils.smoothstep(p.z, 22, 38)],
      wool,
      [
        [d * 31, 132, 8, 7],
        [d * 38, 125, 9, 12.71],
        [d * 44, 111, 17, 11.63],
        [d * 46, 100.42, 31, 10.19],
        ...cuff,
      ],
      'check',
      36,
    );
    s.oval(
      forearm,
      cream,
      d > 0 ? [29, 100.26, 58] : [-37, 111.54, 57.37],
      [7.55, 7.61, 4.83],
      [d > 0 ? 0.17 : -0.41, -d * 0.56, 0],
    );
    panel(s, d, cream, [
      [128, 11, 11.26, 35.64],
      [136, 3, 14, 35.85],
      [142, 0, 14, 33.61],
      [143, 11, 12.7, 27],
    ]);
    panel(s, d, 0x481625, [
      [89, 0, 2, 36.81],
      [112, 0, 16.11, 37.38],
      [130, 12, 19, 36.77],
      [138, 14, 18, 34.24],
    ]);
    panel(s, d, 0x742d39, [
      [97, 0, 1, 37.88],
      [115, 6, 20.12, 38.12],
      [127, 12.11, 31.47, 37.81],
      [132, 14, 21.57, 36.53],
      [141, 13.51, 16, 31.33],
    ]);
    panel(s, d, wool, [
      [125, 15, 18, 37.73],
      [132, 15, 29.41, 38],
      [143, 13, 15, 31.29],
    ]);
    s.stroke('chest', 0x34111d, [
      [d * 13, 140, 30, 0.18],
      [d * 12.2, 126.71, 36.82, 0.22],
      [d * 6, 115, 37.78, 0.21],
      [0, 97, 38, 0.16],
    ]);
  }
  for (const y of [136, 127, 118, 109, 100])
    s.oval('chest', gold, [0, y, y > 114 ? 35.58 : 37.67], [1.12, 1.14, 0.86], undefined, 'metal', 12);
  insignia(s, 23.74, 123, 33.21);
}

export function holloway() {
  const s = new Sculpt();
  suit(s);
  restingHand(s, 23.85, true);
  protractor(s);
  grip(s, -28.31, 117.18, 64);
  portrait(s);
  const member = s.finish();
  member.name = 'Margaret_Holloway';
  return member;
}
