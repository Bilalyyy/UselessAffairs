import { Sculpt } from '../sculpt';
import { sculptPortrait, spectacles, type Portrait } from './portrait';
import { comb, curls, bob, sideburns, whiskers, twist, parting } from './hair';
import { gripCentre, tailor, type Wardrobe } from './wardrobe';
import { magnifier, receipt, ruler, shears, spoon, stamp, key } from './exhibits';

// All exhibits use the centre of the right grip as their local origin.
// The station and the animation profile are supplied independently.
function member(name: string, portrait: Portrait, wardrobe: Wardrobe, exhibit: (s: Sculpt) => void) {
  return () => {
    const s = new Sculpt();
    tailor(s, wardrobe, portrait.skin);
    sculptPortrait(s, portrait);
    s.offset.set(...gripCentre);
    exhibit(s);
    const mesh = s.finish();
    mesh.name = name.replaceAll(' ', '_');
    return mesh;
  };
}

export const pennington = member(
  'Arthur Pennington',
  {
    skin: 0xf0b187,
    iris: 0x446b85,
    hair: 0xb86428,
    brow: 0x813413,
    gaze: -0.52,
    slant: 0.18,
    contour: [5.7, 13.6, 17.9, 18.35],
    nose: [2.78, 10.5, 9.24],
    expression: [1.44, -0.5, 1.36, 5.1, 0.54],
    style(s, face) {
      parting(s, face);
      whiskers(s, face, 'pencil');
      spectacles(s, 'round');
    },
  },
  { coat: 0x344e46, trim: 0x425d50, accent: 0xaf4521, shoulder: 32, collar: 'bow', check: true },
  ruler,
);

export const blackwell = member(
  'Edmund Blackwell',
  {
    skin: 0x93553d,
    iris: 0x704123,
    hair: 0x29232b,
    brow: 0x21151b,
    gaze: 0.69,
    slant: 0.05,
    contour: [10.4, 18.9, 19.8, 20],
    nose: [4.07, 8.56, 6.3],
    expression: [0.96, 2.3, 1.76, 7.44, 1.09],
    style(s, face) {
      comb(s, face, 21, 0.36);
      sideburns(s, face, 9);
      whiskers(s, face, 'curl');
      s.oval('jaw', face.hair, [0, 5.23, 20.91], [5.96, 6.31, 2.48], [0.16, 0, 0]);
      for (let i = -3; i <= 3; i++)
        s.stroke(
          'jaw',
          i === 0 ? 0xa59687 : 0x443943,
          [
            [i, 9.41, 22.19, 0.45],
            [i * 1.31, 5.24, 23.1, 0.7],
            [i * 0.55, -1.6, 21.11, 0.044],
          ],
          'matte',
          10,
          4,
        );
      spectacles(s, 'monocle');
    },
  },
  { coat: 0x282338, trim: 0x433547, accent: 0x68314a, shoulder: 38, collar: 'tie' },
  magnifier,
);

export const ashford = member(
  'Beatrice Ashford',
  {
    skin: 0xca835e,
    iris: 0x415c42,
    hair: 0x352026,
    brow: 0x331b1c,
    gaze: -0.96,
    slant: 0.21,
    pearl: true,
    contour: [7.8, 16.5, 20.5, 19],
    nose: [3.1, 8, 5.75],
    expression: [1.7, 0.32, 0.91, 6.7, 1.68],
    style(s, face) {
      bob(s, face);
      spectacles(s, 'cat');
    },
  },
  { coat: 0x1c555a, trim: 0x307475, accent: 0x741b31, shoulder: 34, collar: 'cameo' },
  receipt,
);

export const fairchild = member(
  'Winston Fairchild',
  {
    skin: 0xe59969,
    iris: 0x527b7a,
    hair: 0x97806b,
    brow: 0x694c36,
    gaze: 0.22,
    slant: -0.055,
    contour: [13, 21.6, 22.65, 20.86],
    nose: [4.82, 8.43, 8.67],
    expression: [-1.11, -0.55, 1.73, 8.15, -1.31],
    style(s, face) {
      comb(s, face, 20.62, 0.82);
      sideburns(s, face, 4.26);
      whiskers(s, face, 'walrus');
      for (let i = 0; i < 3; i++)
        s.stroke(
          'head',
          face.hair,
          [
            [-19, 39, 3, 0.33],
            [-13, 50, 7 + i, 0.8],
            [0, 54.52 + i * 0.48, 3 + i, 0.78],
            [13, 49, 6, 0.1],
          ],
          'matte',
          10,
          4,
        );
    },
  },
  { coat: 0x78502e, trim: 0x60402b, accent: 0x285144, shoulder: 41, collar: 'tie', check: true },
  spoon,
);

export const langley = member(
  'Victoria Langley',
  {
    skin: 0x93563c,
    iris: 0x734425,
    hair: 0x271a24,
    brow: 0x20141a,
    gaze: 0.73,
    slant: 0.15,
    pearl: false,
    contour: [7.84, 15.22, 19.7, 18.66],
    nose: [3.84, 8.95, 6.91],
    expression: [1.35, 0.95, 1.13, 7.11, 0.79],
    style(s, face) {
      curls(s, face, 5.28);
    },
  },
  { coat: 0x572956, trim: 0x7a4166, accent: 0xb07328, shoulder: 35, collar: 'pearls' },
  stamp,
);

export const finch = member(
  'Harold Finch',
  {
    skin: 0xe4a88b,
    iris: 0x5b7181,
    hair: 0x75685e,
    brow: 0x5d4235,
    gaze: 1.19,
    slant: -0.16,
    contour: [5.51, 12.28, 17.97, 19.3],
    nose: [2.91, 11.2, 9.76],
    expression: [-2.56, 1.63, 1.23, 4.81, 2.16],
    style(s, face) {
      comb(s, face, 21, 0.47);
      for (let i = -4; i <= 4; i++)
        s.stroke(
          'head',
          face.hair,
          [
            [i * 2, 49, 8, 2.14],
            [i * 2.42 - 1.8, 54, 6, 2.68],
            [i * 2.86 + 3, 59 - Math.abs(i), 2, 1.84],
            [i * 3 + 7, 60.1 - Math.abs(i), 0, 0.11],
          ],
          'matte',
          14,
          5,
        );
      spectacles(s, 'square');
    },
  },
  { coat: 0x354666, trim: 0x24334e, accent: 0x7d2032, shoulder: 31.4, collar: 'tie' },
  key,
);

export const beckett = member(
  'Florence Beckett',
  {
    skin: 0xedb998,
    iris: 0x46627b,
    hair: 0xe2c591,
    brow: 0x74402a,
    gaze: -0.49,
    slant: 0.045,
    pearl: true,
    contour: [10.5, 18.77, 20.81, 19.1],
    nose: [3.39, 7.83, 6.85],
    expression: [1.71, -1.55, 1.21, 7.87, -0.55],
    style: twist,
  },
  { coat: 0x8d3127, trim: 0x672122, accent: 0x26334b, shoulder: 38.6, collar: 'scarf' },
  shears,
);
