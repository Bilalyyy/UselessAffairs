import { Color, MathUtils, Vector3 } from 'three';
import type { Sculpt } from './sculpt';

const pi = Math.PI;
export const bell = (x: number, width: number) => Math.exp(-((x / width) ** 2));

// Portraits are sculpted around the seated rig's optical centres. Local
// coordinates use the same head origin as Whitmore, with the eyes at y = 32.
export function complexion(base: number) {
  const rose = new Color(0xca5447);
  return (_u: number, _v: number, p: Vector3) => {
    const x = Math.abs(p.x);
    const colour = new Color(base);
    if (p.z < 1) return colour;
    return colour
      .lerp(rose, 0.52 * bell(x - 12, 5.1) * bell(p.y - 24, 4.5) + 0.38 * bell(x, 3) * bell(p.y - 25, 3))
      .multiplyScalar(
        1 -
          0.5 * bell(x - 8, 6.5) * bell(p.y - 33, 4.8) -
          0.26 * bell(p.y - 15, 2) * bell(x, 6) -
          0.26 * bell(p.y - 1, 4),
      );
  };
}

export const jawBlend = (p: Vector3) =>
  (1 - MathUtils.smoothstep(p.y, 151, 156)) * MathUtils.smoothstep(p.z, 14, 30) * 0.7;

export function ear(s: Sculpt, d: number, x: number, pearl?: boolean, skin?: number) {
  s.oval('head', skin ?? 0xd88c6a, [d * x, 25.8, 1], [3.54, 5.45, 2.9], [0, 0, -d * 0.25]);
  s.oval(
    'head',
    skin === undefined ? 0xad5946 : new Color(skin).multiplyScalar(0.52),
    [d * (x + 0.34), 26, 3.02],
    [2.32, 3.99, 1],
    [0, 0, -d * 0.26],
  );
  s.stroke('head', skin === undefined ? 0xf2b38c : new Color(skin).multiplyScalar(1.24), [
    [d * (x - 1), 26.3, 4, 0.1],
    [d * x, 29.7, 3.88, 0.59],
    [d * (x + 2.4), 28, 3.67, 0.62],
    [d * (x + 1), 23, 3.72, 0.12],
  ]);
  if (pearl === undefined) return;
  s.oval('head', 0xf2ae47, [d * x, 21.41, 4], [1.88, 1.9, 1.35], undefined, 'metal');
  s.oval(
    'head',
    pearl ? 0xffe4be : 0xffbf55,
    [d * x, 21.46, 4.95],
    [1.47, 1.5, 1.36],
    undefined,
    pearl ? 'polished' : 'metal',
  );
}

export function eye(
  s: Sculpt,
  d: number,
  iris: number,
  lid: number,
  gaze: number,
  lowerLid = 0xf6ad8b,
  slant = 0.12,
) {
  const cx = 8 * d;
  const x = cx + gaze - d * 0.31;
  s.oval('head', 0xffeddd, [cx, 32, 18.4], [5.05, 2.44, 4.47]);
  for (const [r, z, tint] of [
    [1.99, 22.5, 0x382224],
    [1.76, 22.65, iris],
    [0.99, 22.89, 0x170f18],
  ]) {
    s.oval('head', tint, [x, 32, z], [r, r, 0.39], undefined, 'polished', 16);
  }
  s.oval('head', 0xfff9e0, [x - 0.49, 32.46, 23.27], [0.29, 0.29, 0.09], undefined, 'matte', 10);
  const hinge = d > 0 ? 'eyelidL' : 'eyelidR';
  for (const upper of [true, false]) {
    // Keep the eyeliner attached to the lid throughout the shared blink.
    const edge = (t: number) => (upper ? 0.219 : -0.231) * Math.cos(t) + slant * Math.sin(t);
    const shell = (t: number, a: number) =>
      new Vector3(
        cx + d * 5.65 * Math.sin(t) * Math.cos(a),
        32 + 4.34 * Math.sin(a),
        18.4 + 5.17 * Math.cos(t) * Math.cos(a),
      );
    s.surface(
      upper ? hinge : 'head',
      (_u, v) => new Color(upper ? lid : lowerLid).multiplyScalar(0.65 + 0.35 * Math.sin(v * pi)),
      32,
      12,
      (u, v) => {
        const t = (u - 0.5) * pi * 1.22 * d * (upper ? 1 : -1);
        const a = MathUtils.lerp(edge(t), upper ? 1.565 : -1.565, v);
        const p = shell(t, a);
        if (!upper) p.z -= 2.26 * v;
        return p;
      },
      'matte',
      false,
    );
    if (upper) {
      const lash = [-1.46, -0.8, 0, 0.7, 1.13, 1.53].map((t, i): [number, number, number, number] => {
        const p = shell(t, edge(t));
        return [p.x, p.y, p.z + 0.1, [0.05, 0.16, 0.22, 0.28, 0.21, 0.06][i]];
      });
      lash.push([d * 15.05, 33.58, 17.42, 0.02]);
      s.stroke(hinge, 0x381b1a, lash, 'matte', 8);
    }
  }
}

export function lips(s: Sculpt, z: number, width: number, arch: number, part: number) {
  const top: [number, number, number, number][] = [];
  const bottom: typeof top = [];
  for (let i = -4; i <= 4; i++) {
    const t = i / 4,
      full = 1 - t * t;
    const depth = z - 1.16 * t * t;
    const line = 14.7 - arch * t * t;
    top.push([
      width * t,
      line + (0.47 + part + 0.41 * bell(Math.abs(t) - 0.3, 0.2)) * full,
      depth,
      0.07 + 0.67 * full,
    ]);
    bottom.push([width * t, line - 0.64 * full, depth, 0.06 + 0.81 * full]);
  }
  // Pin both corners to the cheeks. The lining spans the lips and follows
  // the jaw at its lower edge, even at the widest vowel in Speaking.
  const mobility = (p: Vector3) => Math.max(0, 1 - (p.x / width) ** 2);
  const lining = (p: Vector3) => {
    const full = mobility(p);
    const line = 154.7 - arch * (1 - full);
    return MathUtils.clamp((line + (0.48 + part) * full - p.y) / (1.12 + part), 0, full);
  };
  s.surface(
    ['head', 'jaw', lining],
    0x40141b,
    24,
    4,
    (u, v) => {
      const t = (u - 0.5) * 1.96;
      const y = 14.7 - arch * t * t + MathUtils.lerp(-0.64, 0.48 + part, v) * (1 - t * t);
      return new Vector3(t * width, y, z - 1.16 * t * t);
    },
    'matte',
    false,
  );
  s.stroke('head', 0x8d3035, top, 'matte', 12);
  s.stroke(['head', 'jaw', mobility], 0xb95251, bottom, 'matte', 12);
}
