import { Assembly, sides, samples } from './foundry';

function dial(p: Assembly, x: number, y: number, angle: number) {
  const m = p.m;
  for (const [r, z, finish] of [
    [2.93, -7, m.bronze],
    [2.73, -6.7, m.gold],
    [2.45, -6.57, m.black],
    [2.27, -6.48, m.dial],
  ] as const)
    p.shaft(finish, [x, y, z - 0.9], [x, y, z], r);
  for (let i = 0; i <= 24; i++) {
    const a = ((i - 12) * Math.PI) / 16;
    p.box(
      m.black,
      [x + 1.87 * Math.sin(a), y + 1.87 * Math.cos(a), -6.42],
      [i % 4 ? 0.052 : 0.1, i % 4 ? 0.21 : 0.47, 0.08],
      0,
      -a,
    );
  }
  p.shaft(m.black, [x, y, -6.29], [x + 1.79 * Math.sin(angle), y + 1.79 * Math.cos(angle), -6.29], 0.16, 0.04);
  p.oval(m.bronze, [x, y, -6.2], [0.23, 0.23, 0.14]);
}

// A removable set behind the performer. Keep all fittings out of the
// reserved envelope, including the inside faces of the armrests.
export function cabinet(p: Assembly) {
  const m = p.m;
  p.surface(m.walnut, 30, 26, (u, v) => [(2 * u - 1) * (13 + 4.98 * Math.sin(1.72 * v)), 119 + 39.55 * v, -9.29]);
  p.box(m.walnut, [0, 144, -10.2], [34.2, 29, 1.65]);
  p.box(m.bronze, [0, 119.2, 3], [25, 1.25, 24], 0.18);
  const seat = m.hide.clone();
  seat.name = 'Suede';
  seat.roughness = 1;
  seat.metalness = 0;
  p.box(seat, [0, 119.85, 3], [24.8, 0.25, 24], 0.1);
  for (const s of sides) {
    for (const x of [10.8, 16.55]) p.box(m.bronze, [s * x, 144, -9.05], [0.31, 23, 0.46], 0.14);
    // Knurled winding wheels beside the chair, clear of the cymbal sweep.
    const x = s * 14.38;
    p.shaft(m.bronze, [x, 138.76, -8.84], [x, 138.76, -5.65], 1.65);
    p.shaft(m.gold, [x, 138.76, -5.65], [x, 138.76, -5.38], 1.43);
    p.shaft(m.bronze, [x, 138.76, -5.38], [x, 138.76, -5.15], 0.65);
    for (let i = 0; i < 22; i++) {
      const a = (i * Math.PI) / 11;
      const dx = x + 1.66 * Math.cos(a),
        y = 138.76 + 1.66 * Math.sin(a);
      p.shaft(m.gold, [dx, y, -7.2], [dx, y, -5.52], 0.118);
    }
    for (let i = 0; i < 3; i++)
      p.pipe(m.bronze, 0.12, [
        [s * (10 - i * 0.37), 143, -8.8],
        [s * (10 - i * 0.37), 151, -8.8],
        [s * (9 - i * 0.37), 153 - i * 0.3, -8.8],
        [0, 153 - i * 0.3, -8.8],
      ]);
    p.pipe(m.bronze, 0.45, [
      [s * 15.7, 122, 2],
      [s * 15.95, 132, 1],
      [s * 16.8, 146, 1],
      [s * 16.3, 152, 1],
      [s * 12.4, 154, 1],
      [s * 3, 156.1, 3],
    ]);
    for (const y of [132, 134, 146, 148]) p.shaft(m.gold, [s * 16.3, y, 1], [s * 16.3, y + 0.7, 1], 0.8);
    for (const y of [125, 133, 144]) {
      p.oval(m.gold, [s * 13.7, y, -8.3], [0.48, 0.48, 0.53]);
    }
    p.pipe(m.gold, 0.21, [
      [s * 10.45, 122, -6.65],
      [s * 10.45, 142.7, -6.65],
      [s * 9.7, 144.5, -6.65],
      [s * 7, 145, -6.65],
      [0, 145, -6.65],
    ]);
    for (let i = 0; i < 16; i++) p.oval(m.gold, [s * 9.7, 123 + 1.31 * i, -6.18], [0.162, 0.162, 0.15]);
  }
  p.box(m.hide, [0, 132.3, -7.58], [20.8, 25.1, 3.02], 1.48);
  dial(p, -13.56, 149.2, 0.89);
  dial(p, 13.56, 149.2, -0.45);
  // Lower the reading lamp towards the seated performer while keeping
  // the cage above the reserved headroom.
  p.shaft(m.bronze, [0, 154.6, 4], [0, 157, 4], 4.57, 3.45);
  for (const [r, y, finish] of [
    [4.6, 154.6, m.bronze],
    [4.85, 154.02, m.gold],
    [4.32, 153.5, m.bronze],
  ] as const)
    p.shaft(finish, [0, y, 4], [0, y + 0.61, 4], r);
  p.oval(m.bulb, [0, 153.6, 4], [4.05, 1.97, 4.05]);
  for (let i = 0; i < 8; i++) {
    const a = (i * Math.PI) / 4;
    p.pipe(
      m.gold,
      0.106,
      samples(10, (t) => [
        4.12 * Math.cos(t * 1.57) * Math.sin(a),
        153.6 - 2.06 * Math.sin(t * 1.57),
        4 + 4.12 * Math.cos(t * 1.57) * Math.cos(a),
      ]),
    );
  }
  p.oval(m.bronze, [0, 151.54, 4], [0.64, 0.19, 0.64]);
}
