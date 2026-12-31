import { samples, shell, sides } from '../assembly';
import { Part, type Wardrobe } from './palette';

// Measurements are in centimetres, relative to the floor of the seat.
// The double-breasted jacket sits behind the rearmost edge of both plates.
export function uniform(materials: Wardrobe) {
  const p = new Part(materials),
    m = p.m;
  for (const s of sides) {
    p.oval(m.seam, [s * 3.38, 1.87, -5.54], [3.76, 1.87, 3.74]);
    p.oval(m.tunic, [s * 3.65, 1.2, -1.42], [3.4, 1.2, 6.14]);
  }
  shell(p, m.tunic, [
    [2.1, 5.5, 2.23, -6.6],
    [2.47, 6.62, 2.5, -6.6],
    [4.4, 6.15, 2.52, -6.6],
    [10, 6, 2.61, -6.6],
    [14.6, 6.84, 2.58, -6.6],
    [15.63, 6.29, 2.46, -6.6],
    [16.63, 3.3, 2.22, -6.6],
    [16.69, 2.77, 1.9, -6.6],
  ]);
  p.oval(m.chestnut, [0, 17.36, -5.93], [2.69, 2.8, 2.66]);
  p.shaft(m.seam, [0, 16, -5.92], [0, 18.36, -5.92], 3.34, 3.66);
  p.pipe(
    m.braid,
    0.12,
    samples(44, (t) => [
      3.63 * Math.sin(t * 2 * Math.PI),
      17.63 - 1.05 * Math.exp(-Math.min(t, 1 - t) * 31),
      -5.92 + 3.63 * Math.cos(t * 2 * Math.PI),
    ]),
  );
  p.pipe(m.braid, 0.123, [
    [-2.27, 2.56, -4.19],
    [-2.27, 8, -4.11],
    [-2.27, 14.5, -4.14],
    [-1.93, 15.43, -4.15],
    [0, 16.09, -4],
    [0, 16.54, -2.54],
    [0, 17.39, -2.34],
  ]);
  for (const s of sides) {
    for (const y of [4.81, 8.6, 12.36]) {
      const x = s * 1.43;
      p.shaft(m.seam, [x, y, -4.3], [x, y, -3.98], 0.55);
      p.shaft(m.gold, [x, y, -4.04], [x, y, -3.89], 0.48);
      p.oval(m.brass, [x, y, -3.9], [0.39, 0.39, 0.21]);
    }
  }
  // A miniature version of the seal on the doors.
  const x = 2.19,
    y = 14.74,
    z = -4.09;
  p.pipe(m.gold, 0.061, [
    [x - 0.77, y + 0.26, z],
    [x, y + 0.68, z],
    [x + 0.77, y + 0.26, z],
  ]);
  for (const offset of [-0.61, -0.43, 0.19]) p.box(m.gold, [x, y + offset, z], [1.52, 0.084, 0.11]);
  for (let i = -1; i <= 1; i++) p.box(m.gold, [x + 0.42 * i, y - 0.1, z], [0.106, 0.51, 0.11]);
  p.oval(m.gold, [x, y + 0.4, z], [0.085, 0.085, 0.085]);
  return p.finish('DressUniform');
}
