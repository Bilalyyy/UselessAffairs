import { Color, Vector3 } from 'three';
import { bell, complexion, ear, eye, jawBlend, lips } from '../features';
import { profile, type Sculpt } from '../sculpt';

function chignon(s: Sculpt) {
  const tau = Math.PI * 2;
  // Curved hairline, combed from the brow towards the crown.
  s.surface(
    'head',
    (u, v) => new Color(0xb8aaa8).multiplyScalar(0.71 + 0.23 * Math.cos(tau * (u * 43 + v * 2.7))),
    120,
    27,
    (u, v) => {
      const a = u * tau;
      const start = -0.12 + 0.81 * Math.cos(a) + 0.053 * Math.cos(2 * a);
      const b = start + (Math.PI / 2 - 0.002 - start) * v;
      const r = Math.cos(b) * (1 + 0.011 * Math.cos(tau * (u * 43 + v * 2.7)));
      return new Vector3(20 * r * Math.sin(a), 34.7 + 20.5 * Math.sin(b), 21.65 * r * Math.cos(a) - 0.8);
    },
  );
  s.surface(
    'head',
    (u, v) => new Color(0xd8c6bc).multiplyScalar(0.77 + 0.21 * Math.cos(tau * (u * 33 + v * 1.31))),
    92,
    37,
    (u, v) => {
      const a = u * tau,
        b = (v - 0.5) * 3.136;
      const r = Math.cos(b) * (1 + 0.034 * Math.cos(tau * (u * 33 + v * 1.31)));
      return new Vector3(14.37 * r * Math.sin(a), 53.84 + 12.8 * Math.sin(b), 13.9 * r * Math.cos(a) - 16.62);
    },
  );
  s.surface(
    'head',
    0xb87c2f,
    48,
    8,
    (u, v) => {
      const r = 12.2 + 0.52 * Math.cos(tau * v);
      return new Vector3(
        r * Math.sin(tau * u),
        49.7 + 0.74 * Math.sin(tau * v) + 6.8 * Math.cos(tau * u),
        -14.95 + r * Math.cos(tau * u),
      );
    },
    'metal',
  );
}

export function portrait(s: Sculpt) {
  s.offset.set(0, 140, 12);
  const skull = profile([
    [0.7, 0.1, 0.1, 13.4],
    [1.7, 6.61, 6.5, 12.89],
    [5.25, 10.24, 11.84, 8.88],
    [11, 13.75, 15, 5.2],
    [20, 16.1, 17.78, 2.68],
    [26, 18.92, 19.42, 0.84],
    [33, 18.28, 19.56, 0],
    [42, 17.67, 18.53, 0],
    [50, 12, 13, 0],
    [54, 0.05, 0.06, 0],
  ]);
  s.surface(['head', 'jaw', jawBlend], complexion(0xe3a184), 100, 84, (u, v) => {
    const p = skull(u, v),
      x = Math.abs(p.x),
      y = p.y;
    if (p.z > 0) {
      p.z +=
        1.93 * bell(x - 12, 4.54) * bell(y - 24.5, 4.05) -
        1.34 * bell(x - 11.9, 4) * bell(y - 17.9, 3.66) +
        3.58 * bell(x - 8.88, 6.4) * bell(y - 30.32, 4.81) +
        2.09 * bell(x - 6, 5.12) * bell(y - 36.81, 3.08) +
        bell(x, 2.91) * (6.3 * bell(y - 27.5, 6.82) + 2.93 * bell(y - 24.1, 2.64)) +
        1.76 * bell(x, 5) * bell(y - 5.43, 2.45) -
        1.1 * bell(x, 5) * bell(y - 10, 1.66) -
        0.92 * bell(x - 6.87 + (y - 20) * 0.38, 0.81) * bell(y - 19, 5.9) -
        0.68 * bell(x - 1.36, 0.45) * bell(y - 38, 3);
    }
    return p;
  });
  for (const d of [-1, 1]) {
    ear(s, d, 18.41, true);
    s.oval('head', 0xca7963, [d * 2.27, 23.32, 22.12], [1.57, 1.32, 2.33]);
    s.oval('head', 0x672b20, [d * 2.22, 22.8, 24.26], [0.86, 0.33, 0.36], [0, 0, 0.14 * d]);
    eye(s, d, 0x566f5f, 0xefada0, -0.94);
    s.stroke('head', 0x4b2b28, [
      [d * 1.98, 35.62, 21.45, 0.11],
      [d * 3.76, 36.12, 21.61, 0.76],
      [d * 9.9, 40.18, 17.41, 0.64],
      [d * 12.51, 40.21, 14.28, 0.43],
      [d * 15.87, 36.44, 11.22, 0.035],
    ]);
  }
  lips(s, 21.24, 5.59, 1.25, 0);
  chignon(s);
  s.offset.set(0, 0, 0);
}
