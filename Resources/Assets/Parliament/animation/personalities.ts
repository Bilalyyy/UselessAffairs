import type { AnimationProfile } from './seated';

// A slow survey of the benches, then a refusal to dignify the remark.
export const solemn = {
  listening: [
    [0, 0],
    [1.5, -2],
    [2.9, -2, -14],
    [4.2, -2, -14],
    [4.75, 4, -14],
    [5.4, -2, -14],
    [7.2, -2, 14],
    [9.6, -2, 14],
    [11, 0],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.5, -10],
      [0.95, -10],
      [1.34, -7, -12],
      [1.88, -7, 11],
      [2.36, -6, -6],
      [2.95, 0],
    ],
  },
} as const satisfies AnimationProfile;

// A quick double nod, followed on objection by the presentation of evidence.
export const impatient = {
  listening: [
    [0, 0],
    [0.8, 0],
    [1.2, 2, 16],
    [2.1, 2, 16],
    [2.32, 7, 16],
    [2.57, 1, 16],
    [2.78, 6, 16],
    [3.04, 1, 16],
    [4.9, 1, 16],
    [5.35, 4, -8],
    [6.9, 4, -8],
    [7.28, -2, 12, -3],
    [10.25, -2, 12, -3],
    [10.7, 0],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.24, -6, 4],
      [0.46, 4, 8],
      [0.77, -3, 8],
      [1.2, -3, 8],
      [1.7, 0],
    ],
    forearmR: [
      [0, 0],
      [0.11, 0],
      [0.43, -17],
      [0.6, -13],
      [0.78, -16],
      [1.15, -16],
      [1.7, 0],
    ],
  },
} as const satisfies AnimationProfile;

// A sustained sideways appraisal and two deliberate taps of the wrist.
export const sceptical = {
  listening: [
    [0, 0],
    [1.6, 0, -10],
    [2.5, -2, -10, 8],
    [5.6, -2, -10, 8],
    [6.3, 3, -14, 4],
    [7.9, 3, -14, 4],
    [8.9, 1, 6, -4],
    [10.6, 1, 6, -4],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.42, 5, -6, -9],
      [1.2, 5, -6, -9],
      [1.65, -4, -6, -9],
      [2.4, 0],
    ],
    handR: [
      [0, 0],
      [0.26, 0],
      [0.58, 0, 0, 9],
      [0.74, 0],
      [1.02, 0, 0, 7],
      [1.18, 0],
      [2.4, 0],
    ],
  },
} as const satisfies AnimationProfile;
