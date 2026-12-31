import { Color, Vector3 } from 'three';
import { bell, complexion, ear, eye, jawBlend, lips } from '../features';
import { profile, type Sculpt } from '../sculpt';

export interface Portrait {
  skin: number;
  iris: number;
  hair: number;
  brow: number;
  gaze: number;
  slant: number;
  pearl?: boolean;
  // Widths vary independently at the chin, jaw, cheekbone and temple.
  contour: [chin: number, jaw: number, cheek: number, temple: number];
  nose: [width: number, length: number, projection: number];
  expression: [browSlope: number, asymmetry: number, browWeight: number, lipWidth: number, frown: number];
  style: (s: Sculpt, portrait: Portrait) => void;
}

export function sculptPortrait(s: Sculpt, face: Portrait) {
  s.offset.set(0, 140, 12);
  const [chin, jaw, cheek, temple] = face.contour;
  const [width, length, projection] = face.nose;
  const [slope, lift, weight, mouth, frown] = face.expression;
  const skull = profile([
    [0.4, 0.1, 0.1, 11],
    [1.8, chin, 8, 11.1],
    [6, (chin + jaw) * 0.55, 14.3, 6.3],
    [13, jaw, 17.1, 3.6],
    [23, cheek, 19.6, 1.2],
    [32, temple, 19.45, 0],
    [41, temple * 0.97, 18.3, 0],
    [49, temple * 0.74, 14, -0.6],
    [53, temple * 0.39, 8, -0.8],
    [54.5, 0.08, 0.08, -1],
  ]);
  const tip = 32 - length;
  const blush = complexion(face.skin);
  s.surface(
    ['head', 'jaw', jawBlend],
    (u, v, p) => {
      // Preserve the undertone of darker skin under the warm chamber lights.
      const colour = new Color(face.skin);
      return colour.lerp(blush(u, v, p), Math.min(1, 0.32 + colour.r));
    },
    96,
    78,
    (u, v) => {
      const p = skull(u, v);
      if (p.z <= 0) return p;
      const x = Math.abs(p.x),
        y = p.y;
      p.z +=
        2.7 * bell(x - 12, 5) * bell(y - 24, 4.8) +
        (3.9 - (temple - 18) * 0.21) * bell(x - 8.9, 6.2) * bell(y - 30.5, 4.8) +
        2.25 * bell(x - 6, 5.4) * bell(y - 36.4, 3.1) +
        projection * bell(x, width) * (0.64 * bell(y - 28, 7.1) + 0.56 * bell(y - tip, 2.7)) -
        0.95 * bell(x - 7.6 + (y - 18) * 0.47, 0.74) * bell(y - 19, 5) -
        0.73 * bell(x - 1.6, 0.54) * bell(y - 38, 2.8) +
        1.72 * bell(x, chin * 0.68) * bell(y - 5.9, 2.8) -
        1.07 * bell(y - 10.6, 1.8) * bell(x, 5);
      return p;
    },
  );
  for (const d of [-1, 1]) {
    ear(s, d, (cheek + temple) / 2 - 0.6, face.pearl, face.skin);
    const wing = width * 0.78;
    s.oval(
      'head',
      new Color(face.skin).multiplyScalar(0.82),
      [d * wing, tip - 0.6, 22.52],
      [width * 0.56, 1.43, 2.18],
    );
    s.oval('head', 0x491f1a, [d * wing, tip - 1.14, 24.47], [width * 0.29, 0.36, 0.31], [0, 0, 0.18 * d]);
    eye(s, d, face.iris, face.skin, face.gaze, face.skin, face.slant);
    const peak = 37.8 + lift * d;
    s.stroke(
      'head',
      face.brow,
      [
        [d * 2.3, 37 - slope, 21.3, 0.14],
        [d * 4.6, 37.4 - slope, 21.1, weight],
        [d * 9.2, peak, 18.9, weight * 0.96],
        [d * 12.73, peak + slope * 0.6 - 0.44, 15.18, weight * 0.73],
        [d * 16.6, peak + slope - 3, 10.7, 0.06],
      ],
      'matte',
      16,
      5,
    );
  }
  lips(s, 21.25, mouth, frown, 0.12);
  face.style(s, face);
  s.offset.set(0, 0, 0);
}

// Swept wire frames follow the temples. A single rim hangs from a chain.
export function spectacles(s: Sculpt, kind: 'round' | 'square' | 'cat' | 'monocle') {
  const tint = { round: 0xeabe73, square: 0x321e17, cat: 0x68202b, monocle: 0xe7b354 }[kind];
  const wire = kind === 'round' || kind === 'monocle';
  const finish = wire ? 'metal' : 'polished';
  for (const d of kind === 'monocle' ? [1] : [-1, 1]) {
    s.surface(
      'head',
      tint,
      56,
      10,
      (u, v) => {
        const a = u * Math.PI * 2,
          b = v * Math.PI * 2;
        const curve = (x: number) => Math.sign(x) * Math.pow(Math.abs(x), kind === 'square' ? 0.53 : 1);
        const x = curve(Math.sin(a)),
          y = curve(Math.cos(a));
        const r = (wire ? 0.34 : 0.68) * Math.cos(b);
        const kick = kind === 'cat' ? Math.pow(Math.max(0, x), 3) : 0;
        return new Vector3(
          d * (8.8 + (6.38 + r) * x + kick),
          31.15 + ((wire ? 5.86 : 4.33) + r) * y + 2.55 * kick,
          25.1 - 1.46 * x - 0.49 * Math.sin(b),
        );
      },
      finish,
    );
    if (kind !== 'monocle')
      s.stroke(
        'head',
        tint,
        [
          [d * 15, 31.2, 23.6, 0.56],
          [d * 17, 32, 20, 0.52],
          [d * 20, 32.4, 8, 0.37],
          [d * 19.71, 30.6, -1, 0.22],
        ],
        finish,
      );
  }
  if (kind === 'monocle')
    s.stroke(
      'head',
      tint,
      [
        [14.78, 29.2, 23.9, 0.18],
        [18, 14, 21, 0.18],
        [22.3, 9, 13, 0.16],
        [21, 22.6, 3, 0.17],
      ],
      'metal',
      6,
    );
  else
    s.stroke(
      'head',
      tint,
      [
        [-2.63, 31, 26.5, 0.43],
        [0, 32.9, 26.99, wire ? 0.35 : 0.68],
        [2.63, 31, 26.5, 0.43],
      ],
      finish,
    );
}
