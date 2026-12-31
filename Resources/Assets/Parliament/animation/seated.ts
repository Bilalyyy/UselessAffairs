import { AnimationClip, Euler, Quaternion, QuaternionKeyframeTrack } from 'three';
import type { Joint } from '../characters/rig';

type Key = readonly [seconds: number, pitch: number, yaw?: number, roll?: number];
type Keys = readonly Key[];

const armJoints = ['armL', 'forearmL', 'handL', 'armR', 'forearmR', 'handR'] as const satisfies readonly Joint[];
type Gesture = { readonly head: Keys } & Partial<Record<(typeof armJoints)[number], Keys>>;

// Listening owns the neck. A single foreground gesture can move the head
// and arms without interrupting the gaze, breathing or eyelids.
export interface AnimationProfile {
  readonly listening?: Keys;
  readonly speaking?: Keys;
  readonly indignation?: Gesture;
}

// Local rotations relative to the shared seated bind pose, in degrees.
function turn(joint: Joint, keys: Keys) {
  const rad = Math.PI / 180;
  return new QuaternionKeyframeTrack(
    joint + '.quaternion',
    keys.map(([time]) => time),
    keys.flatMap(([, x, y = 0, z = 0]) =>
      new Quaternion().setFromEuler(new Euler(x * rad, y * rad, z * rad, 'YXZ')).toArray(),
    ),
  );
}

const blinks: Keys = [
  [0, 0],
  [2.1, 0],
  [2.18, 26],
  [2.23, 26],
  [2.36, 0],
  [5.5, 0],
  [5.58, 26],
  [5.72, 0],
  [9.25, 0],
  [9.34, 26],
  [9.51, 0],
  [12, 0],
];

const breathing: Keys = [
  [0, 0],
  [1.8, -0.33],
  [4, 0],
  [5.9, -0.38],
  [8, 0],
  [9.7, -0.32],
  [12, 0],
];

const articulation: Keys = [
  [0, 0],
  [0.18, 0],
  [0.28, 8],
  [0.45, 3],
  [0.53, 6],
  [0.67, 0],
  [0.81, 4],
  [0.94, 0],
  [1.33, 0],
  [1.44, 7],
  [1.62, 2],
  [1.77, 5],
  [1.85, 0],
  [2.06, 8],
  [2.23, 1],
  [2.31, 5],
  [2.47, 0],
  [2.73, 0],
  [2.87, 6],
  [2.98, 2],
  [3.11, 8],
  [3.32, 0],
  [3.6, 0],
];

const neutralListening: Keys = [
  [0, 0],
  [1.9, 1],
  [2.5, 2, -17, 2],
  [4.9, 1, -17, 2],
  [5.4, 2, -14, 2],
  [6.15, 0, 14, -3],
  [8.65, 1, 15, -3],
  [9.7, 0, 0],
  [12, 0],
];

const neutralSpeaking: Keys = [
  [0, 0],
  [0.32, -4],
  [0.62, 2],
  [0.94, 0],
  [1.72, -3, 2, -2],
  [2.21, 2],
  [2.85, -2],
  [3.13, 3],
  [3.6, 0],
];

const neutralIndignation: Gesture = {
  head: [
    [0, 0],
    [0.3, -6],
    [0.65, -6, 6],
    [1, -6, -6],
    [1.45, 0],
  ],
};

// Build fresh tracks for each asset. Exporters and mixers may mutate clips.
export function seatedClips(profile: AnimationProfile = {}) {
  const listening = new AnimationClip('Listening', 12, [
    turn('chest', breathing),
    turn('neck', profile.listening ?? neutralListening),
    turn('eyelidL', blinks),
    turn('eyelidR', blinks),
  ]);
  const speaking = new AnimationClip('Speaking', 3.6, [
    turn('head', profile.speaking ?? neutralSpeaking),
    turn('jaw', articulation),
  ]);
  const gesture = profile.indignation ?? neutralIndignation;
  const tracks = [turn('head', gesture.head)];
  for (const joint of armJoints) {
    const keys = gesture[joint];
    if (keys) tracks.push(turn(joint, keys));
  }
  const indignation = new AnimationClip('Indignation', -1, tracks);
  return { listening, speaking, indignation };
}
