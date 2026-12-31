import { Color, MathUtils } from 'three';
import { profile, type Sculpt } from '../sculpt';
import { grip, insignia, legs, panel, restingHand } from '../tailoring';

export const gripCentre = [-23, 115, 63.2] as const;

export interface Wardrobe {
  coat: number;
  trim: number;
  accent: number;
  shoulder: number;
  collar: 'tie' | 'bow' | 'cameo' | 'scarf' | 'pearls';
  check?: boolean;
}
const linen = 0xffe6c3,
  gold = 0xf4bc5f;

function cravat(s: Sculpt, { accent, collar }: Wardrobe) {
  if (collar === 'tie') {
    s.surface(
      'chest',
      accent,
      20,
      16,
      profile([
        [104, 0.18, 0.18, 36.9],
        [111, 5, 1.5, 36.8],
        [124, 3.9, 1.8, 36],
        [133, 2.3, 1.37, 35.2],
      ]),
    );
    for (let i = 0; i < 4; i++)
      s.stroke(
        'chest',
        gold,
        [
          [-3, 114 + i * 4, 37.88 - i * 0.21, 0.16],
          [0, 115 + i * 4, 38.55 - i * 0.19, 0.21],
          [3, 116 + i * 4, 37.8 - i * 0.19, 0.16],
        ],
        'metal',
        6,
      );
  }
  if (collar === 'bow' || collar === 'scarf')
    for (const d of [-1, 1]) {
      s.oval('chest', accent, [d * 6.44, 132, 35.65], [6.54, 4.6, 2.32], [0, 0, d * 0.23]);
      s.stroke('chest', new Color(accent).multiplyScalar(0.52), [
        [d * 2, 132, 37.62, 0.27],
        [d * 6, 132, 38, 0.52],
        [d * 10, 131, 37.18, 0.08],
      ]);
    }
  if (collar === 'pearls' || collar === 'cameo') {
    for (let i = -9; i <= 9; i++) {
      const x = i * 1.39;
      s.oval(
        'chest',
        linen,
        [x, 126 + x * x * 0.064, 36.9 - x * x * 0.013],
        [0.91, 0.95, 0.88],
        undefined,
        'polished',
        10,
      );
    }
    if (collar === 'cameo') {
      s.oval('chest', gold, [0, 125, 37], [3.6, 4.51, 1.4], undefined, 'metal');
      s.oval('chest', accent, [0, 125, 37.94], [2.95, 3.85, 1.28], undefined, 'polished');
      s.oval('chest', linen, [-0.92, 126.38, 39.1], [0.5, 0.74, 0.2]);
    }
  } else s.oval('chest', accent, [0, 132.2, 36.7], [3.48, 3, 2.36]);
}

export function tailor(s: Sculpt, suit: Wardrobe, skin: number) {
  const { coat, trim, shoulder: w, check } = suit;
  const fabric = check ? 'check' : 'matte';
  const shade = new Color(coat).multiplyScalar(0.54);
  const nail = new Color(skin).lerp(new Color(0xf7bb9b), 0.22).getHex();
  s.oval('neck', new Color(skin).multiplyScalar(0.73), [0, 140, 11], [12.2, 12, 12.8]);
  s.surface(
    ['spine', 'chest', (p) => MathUtils.smoothstep(p.y, 80, 106)],
    coat,
    60,
    36,
    profile([
      [59, 22, 13, 4],
      [74, w * 0.94, 20, 9],
      [98, w * 1.07, 23, 10],
      [118, w * 1.11, 23, 9],
      [132, w * 1.1, 19, 8],
      [138, w * 0.93, 16, 9],
      [143, 12, 12, 10],
    ]),
    fabric,
  );
  s.oval('chest', linen, [0, 127, 29], [14.5, 16, 6.66]);
  for (const d of [-1, 1]) {
    legs(s, d, coat);
    const arm = d > 0 ? 'armL' : 'armR',
      forearm = d > 0 ? 'forearmL' : 'forearmR';
    const cuff: [number, number, number, number][] =
      d > 0
        ? [
            [39, 101.4, 46, 8.98],
            [30, 100.8, 57.1, 8.22],
            [29.85, 100.8, 57.31, 6.36],
          ]
        : [
            [-40, 103.68, 45, 9.11],
            [-34, 109.7, 55.61, 8.34],
            [-33.8, 109.81, 55.84, 6.84],
          ];
    s.oval(arm, coat, [d * w, 126.8, 8.86], [11.86, 12.17, 11.64], undefined, fabric);
    s.stroke(
      [arm, forearm, (p) => MathUtils.smoothstep(p.z, 22, 38)],
      coat,
      [
        [d * (w - 6), 132, 9, 6.8],
        [d * (w + 1), 125, 9, 12.1],
        [d * (w + 6), 112, 18, 10.77],
        [d * (w * 0.48 + 26), 101.74, 31, 9.63],
        ...cuff,
      ],
      fabric,
      28,
    );
    s.oval(
      forearm,
      linen,
      d > 0 ? [29, 100.6, 58] : [-32.57, 110.84, 57],
      [7.16, 7.48, 4.9],
      [d > 0 ? 0.17 : -0.42, -d * 0.58, 0],
    );
    for (let i = 0; i < 3; i++)
      s.oval(
        forearm,
        gold,
        [d * (d > 0 ? 35.2 : 39) + d * i * 1.72, d > 0 ? 99.5 : 109 - i * 0.82, 60 - i * 2.13],
        [1, 1, 1],
        undefined,
        'metal',
        10,
      );
    panel(s, d, linen, [
      [125, 10.8, 11, 36.37],
      [135, 2, 15, 36.5],
      [142, 0, 14, 33.3],
      [143, 10, 13, 27],
    ]);
    panel(s, d, shade, [
      [85, 0, 6, 36],
      [108, 0, 17, 36.1],
      [129, 12, 21, 36.1],
      [137, 14, 18, 33.8],
    ]);
    panel(s, d, trim, [
      [92, 0, 1, 37.11],
      [111, 5, 19, 37.43],
      [125, 12, w * 0.82, 37.48],
      [129, 13.21, 22.2, 36.59],
      [141, 13, 15, 31.44],
    ]);
    panel(s, d, coat, [
      [123, 14, 18, 37.21],
      [131, 14, w * 0.76, 37.94],
      [142, 13.32, 14.55, 31.37],
    ]);
    s.stroke('chest', shade, [
      [d * 13, 139, 31, 0.19],
      [d * 12.21, 125, 36.17, 0.24],
      [d * 5, 111, 37.35, 0.22],
      [0, 92, 37, 0.14],
    ]);
    for (const y of [99, 107])
      s.oval('chest', gold, [d * (y === 99 ? 5 : 7), y, 36.85], [1.21, 1.26, 0.67], undefined, 'metal', 12);
  }
  if (suit.collar === 'scarf') {
    for (const d of [-1, 1])
      panel(s, d, suit.accent, [
        [110, 6, 11, 38.15],
        [117, 3, 9, 38.8],
        [132, 0, 3, 37.64],
      ]);
  }
  if (suit.collar === 'pearls' || suit.collar === 'cameo') {
    for (const y of [114, 120]) s.oval('chest', gold, [0, y, 36.4], [1.16, 1.18, 0.88], undefined, 'metal');
    for (const d of [-1, 1])
      s.stroke(
        'chest',
        gold,
        [
          [d * 14, 138, 32, 0.11],
          [d * 12, 125, 36.5, 0.22],
          [d * 5.2, 111, 37.64, 0.19],
          [0, 93, 37.23, 0.14],
        ],
        'metal',
        7,
      );
  }
  cravat(s, suit);
  insignia(s, 21.4, 122, 33.21);
  restingHand(s, 23.6, suit.collar === 'cameo', skin, nail);
  grip(s, ...gripCentre, skin, nail);
}
