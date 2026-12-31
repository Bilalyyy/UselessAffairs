import { MathUtils, Vector3 } from 'three';
import { profile, Sculpt } from '../sculpt';
import { grip, insignia, legs, panel, restingHand } from '../tailoring';
import { portrait } from './portrait';

const navy = 0x212137,
  cream = 0xf3dfbf,
  gold = 0xe6ac4d;

function blouse(s: Sculpt) {
  s.surface(
    ['chest', 'neck', (p) => MathUtils.smoothstep(p.y, 132, 143)],
    0xd98c6b,
    36,
    21,
    profile([
      [124, 13, 12, 10],
      [132, 8.17, 9.2, 9],
      [142, 7.69, 8, 9.22],
      [150, 9.67, 10, 10],
      [156, 12, 11, 11],
    ]),
  );
  s.surface(
    'chest',
    cream,
    48,
    28,
    profile([
      [90, 7, 3, 24],
      [108, 11.8, 4, 24.4],
      [125, 12.2, 6, 20],
      [131, 10, 10, 12],
      [137, 8.94, 9.62, 9],
    ]),
  );
  for (let i = -3; i <= 3; i++) {
    const x = i * 2;
    s.stroke(
      'chest',
      i === 0 ? 0xe1c594 : 0xf7e3c7,
      [
        [x * 0.63, 132, 20.52, 0.21],
        [x, 124.5, 26.01 - 0.017 * x * x, 0.3],
        [x, 108, 28.4 - 0.014 * x * x, 0.27],
        [x * 0.42, 94, 27.41, 0.18],
      ],
      'matte',
      7,
    );
  }
  // Fluted high collar with a scalloped silk edge.
  s.surface('chest', cream, 112, 16, (u, v) => {
    const angle = u * 2 * Math.PI;
    const r = 9.27 + 0.67 * v + 0.24 * Math.sin(angle * 21) * v + 0.16 * Math.cos(v * Math.PI * 5);
    return new Vector3(
      r * Math.sin(angle),
      130 + v * 8.04 + 0.52 * v ** 4 * Math.sin(angle * 21),
      10.27 + (r + 1.48) * Math.cos(angle),
    );
  });
  for (const [y, z] of [
    [135, 21.41],
    [131, 21.55],
    [126, 25.91],
    [121, 27.51],
    [115, 28.31],
    [109, 28.5],
    [103, 28.61],
  ]) {
    s.oval('chest', gold, [0, y, z], [0.74, 0.86, 0.61], undefined, 'metal', 12);
  }
}

function jacket(s: Sculpt) {
  s.surface(
    ['spine', 'chest', (p) => MathUtils.smoothstep(p.y, 80, 107)],
    navy,
    58,
    35,
    profile([
      [59, 22, 14, 4],
      [70, 28, 17, 7],
      [91, 24, 14, 9],
      [111, 28, 16, 9],
      [122, 32, 14, 8],
      [128, 31, 13, 8],
      [133, 11, 11, 9],
    ]),
  );
  for (const d of [-1, 1]) {
    legs(s, d, navy);
    const arm = d > 0 ? 'armL' : 'armR',
      forearm = d > 0 ? 'forearmL' : 'forearmR';
    s.oval(arm, navy, [d * 31, 121.4, 8], [8.13, 10.49, 9.23], [0, 0, d * 0.21]);
    s.stroke(
      [arm, forearm, (p) => MathUtils.smoothstep(p.z, 24, 38)],
      navy,
      [
        [d * 27, 126, 8, 5],
        [d * 31.86, 120, 9, 8.21],
        [d * 35, 105, 16, 7.19],
        [d * 37.68, 98.77, 32.55, 7.12],
        [d * 34, 99.66, 46, 7.48],
        [d * 26, 100.01, 60, 6.5],
        [d * 24, 100.26, 61, 6.15],
      ],
      'matte',
      22,
    );
    s.oval(forearm, cream, [d * 23.25, 100.16, 61.35], [5.9, 5.7, 4.63], [0, -d * 0.92, 0]);
    for (let i = 0; i < 3; i++)
      s.oval(
        forearm,
        gold,
        [d * (30.45 + 2.2 * i), 98.77, 63 - i * 2.19],
        [0.86, 0.87, 0.78],
        undefined,
        'metal',
        11,
      );
    panel(
      s,
      d,
      navy,
      [
        [84, 1, 4, 26],
        [103, 4, 20, 29],
        [119, 9.53, 26, 28.96],
        [128, 10, 22, 24.95],
        [132, 8.56, 14, 20.94],
      ],
      0.013,
    );
    panel(
      s,
      d,
      0x303047,
      [
        [87, 1, 2, 28],
        [107, 6, 14, 30.2],
        [121, 9.31, 22.88, 29.54],
        [124, 10, 16, 27.98],
        [132, 9.46, 11, 22.36],
      ],
      0.014,
    );
    panel(
      s,
      d,
      0x343348,
      [
        [120, 11, 13, 29.81],
        [124, 10, 20, 28.84],
        [133.63, 9.1, 10, 21.1],
      ],
      0.014,
    );
    s.stroke('chest', 0x171625, [
      [d * 10, 131, 22, 0.15],
      [d * 9.41, 121, 28.14, 0.23],
      [d * 6, 108, 30.01, 0.2],
      [d * 0.89, 89, 28, 0.11],
    ]);
  }
  insignia(s, 18.54, 115.5, 25.95);
}

function pencil(s: Sculpt) {
  s.stroke(
    'handR',
    0xffb529,
    [
      [-12, 96, 70, 0.79],
      [-12.95, 110, 70, 0.79],
      [-14.27, 129, 70, 0.79],
    ],
    'matte',
    6,
  );
  s.stroke(
    'handR',
    gold,
    [
      [-14.27, 128.78, 70, 0.83],
      [-14.46, 131.42, 70, 0.83],
    ],
    'metal',
    12,
  );
  s.oval('handR', 0xd48178, [-14.47, 131.64, 70], [0.82, 1.24, 0.82]);
  s.stroke(
    'handR',
    0xf1d49a,
    [
      [-12, 96.2, 70, 0.8],
      [-11.81, 93.62, 70, 0.21],
    ],
    'matte',
    6,
  );
  s.stroke(
    'handR',
    0x241926,
    [
      [-11.82, 93.81, 70, 0.23],
      [-11.8, 93.01, 70, 0.015],
    ],
    'matte',
    6,
  );
}

export function pritchard() {
  const s = new Sculpt();
  jacket(s);
  blouse(s);
  restingHand(s, 17.36, false);
  pencil(s);
  grip(s, -12.5, 104, 70);
  portrait(s);
  const member = s.finish();
  member.name = 'Eleanor_Pritchard';
  return member;
}
