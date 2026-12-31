import { AnimationClip, Euler, Quaternion, QuaternionKeyframeTrack } from 'three';
import type { Joint } from '../characters/rig';

type Key = [seconds: number, pitch: number, yaw?: number, roll?: number];

// Local rotations relative to the shared seated bind pose, in degrees.
// The clips use disjoint joints so a member can speak while looking around.
function turn(joint: Joint, keys: Key[]) {
  const rad = Math.PI / 180;
  return new QuaternionKeyframeTrack(
    joint + '.quaternion',
    keys.map(([time]) => time),
    keys.flatMap(([, x, y = 0, z = 0]) =>
      new Quaternion().setFromEuler(new Euler(x * rad, y * rad, z * rad, 'YXZ')).toArray(),
    ),
  );
}

const blinks: Key[] = [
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

export const listening = new AnimationClip('Listening', 12, [
  turn('chest', [
    [0, 0],
    [1.8, -0.33],
    [4, 0],
    [5.9, -0.38],
    [8, 0],
    [9.7, -0.32],
    [12, 0],
  ]),
  turn('neck', [
    [0, 0],
    [1.9, 1],
    [2.5, 2, -17, 2],
    [4.9, 1, -17, 2],
    [5.4, 2, -14, 2],
    [6.15, 0, 14, -3],
    [8.65, 1, 15, -3],
    [9.7, 0, 0],
    [12, 0],
  ]),
  turn('eyelidL', blinks),
  turn('eyelidR', blinks),
]);

// A short, silent articulation study. Start and end in the neutral pose.
export const speaking = new AnimationClip('Speaking', 3.6, [
  turn('head', [
    [0, 0],
    [0.32, -4],
    [0.62, 2],
    [0.94, 0],
    [1.72, -3, 2, -2],
    [2.21, 2],
    [2.85, -2],
    [3.13, 3],
    [3.6, 0],
  ]),
  turn('jaw', [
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
  ]),
]);
