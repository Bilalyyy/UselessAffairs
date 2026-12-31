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

// Count three units, then hold the ruler up for inspection.
export const methodical = {
  listening: [
    [0, 0],
    [1, 5, -8],
    [2, 1, -8],
    [3, 5, -8],
    [4, 1, -8],
    [5, 5, -8],
    [6, 1, -8],
    [8, 0, 14],
    [11, 0, 14],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.4, 6, -9],
      [0.9, 6, -9],
      [1.31, -5, 6],
      [2.15, 0],
    ],
    forearmR: [
      [0, 0],
      [0.56, -15],
      [1.46, -15],
      [2.15, 0],
    ],
  },
} as const satisfies AnimationProfile;

// Test each interpretation against the other side of the room.
export const literal = {
  listening: [
    [0, 0],
    [2, 0, 14, 5],
    [5, 0, 14, 5],
    [6.3, 1, -11, -6],
    [9.6, 1, -11, -6],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.7, 4, -14, -4],
      [1.6, 4, -14, -4],
      [2.05, -4, 6],
      [2.7, 0],
    ],
    forearmR: [
      [0, 0],
      [0.78, -22],
      [1.73, -22],
      [2.7, 0],
    ],
  },
} as const satisfies AnimationProfile;

// Trace the figures down the receipt, then look up at the House.
export const frugal = {
  listening: [
    [0, 0],
    [1, 2, -12],
    [3.8, 10, -12],
    [4.18, -2, 7],
    [6.9, -2, 7],
    [8.8, 8, -11],
    [10, 8, -11],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.41, -5, 5],
      [0.75, 2, 5],
      [1.14, -2, 5],
      [1.85, 0],
    ],
    forearmR: [
      [0, 0],
      [0.46, -12],
      [0.88, -6],
      [1.24, -12],
      [1.85, 0],
    ],
  },
} as const satisfies AnimationProfile;

// A slow, conversational agreement followed by a single emphatic nod.
export const genial = {
  listening: [
    [0, 0],
    [2, 2, 13, -4],
    [3, 6, 13, -4],
    [4, 0, 13, -4],
    [7, 0, -9, 3],
    [10, 0, -9, 3],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.9, -7],
      [1.29, 8],
      [1.78, -3],
      [2.31, 0],
    ],
    forearmR: [
      [0, 0],
      [0.94, -11],
      [1.62, -5],
      [2.31, 0],
    ],
  },
} as const satisfies AnimationProfile;

// Lift the seal, stamp once and wait for acknowledgement.
export const executive = {
  listening: [
    [0, 0],
    [1, -3, 11],
    [3.7, -3, 11],
    [4.4, 4, 11],
    [4.9, -2, 11],
    [6.3, -2, -14],
    [10.7, -2, -14],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.67, -4, -5],
      [0.91, 5, -5],
      [1.39, -2],
      [2, 0],
    ],
    forearmR: [
      [0, 0],
      [0.6, -16],
      [0.89, 0],
      [2, 0],
    ],
  },
} as const satisfies AnimationProfile;

// Look for the next claimant on both benches.
export const apprehensive = {
  listening: [
    [0, 0],
    [0.62, 2, 15],
    [2.47, 2, 15],
    [2.93, 1, -16],
    [4.8, 1, -16],
    [5.5, 0, 7],
    [7, -4, 7],
    [8.1, -2, -9],
    [11, -2, -9],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.31, -8, 7, 5],
      [0.61, -6, -8],
      [0.92, -5, 8],
      [1.21, -4, -5],
      [1.95, 0],
    ],
  },
} as const satisfies AnimationProfile;

// Draw a sharp distinction and close the matter.
export const decisive = {
  listening: [
    [0, 0],
    [1.4, -5, -10],
    [4, -5, -10],
    [4.6, 3, 10],
    [5.3, 0, 10],
    [9.7, 0, 10],
    [10.4, 3],
    [12, 0],
  ],
  indignation: {
    head: [
      [0, 0],
      [0.24, -3, 8],
      [0.71, 7, -5],
      [1.05, 0, -5],
      [1.65, 0],
    ],
    forearmR: [
      [0, 0],
      [0.28, -14],
      [0.7, -2],
      [1.18, -5],
      [1.65, 0],
    ],
  },
} as const satisfies AnimationProfile;
