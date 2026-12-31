import { AnimationClip, Euler, Quaternion, QuaternionKeyframeTrack, VectorKeyframeTrack } from 'three';
import { pose } from '../characters/cymbalist/rig';

// Time, half-spread, lift, nod and eyelid opening. Hold contact for just
// over one gallery frame, then recoil before the second, sharper stroke.
type Beat = [time: number, spread: number, lift: number, pitch: number, blink: number];
const beats: Beat[] = [
  [0, 1, 0, 0, 1],
  [0.32, 1, 0, -0.022, 1],
  [0.53, 1.065, 0.64, -0.067, 1],
  [0.71, 0.58, 0.5, -0.022, 1],
  [0.81, 0, 0.36, 0.08, 0.09],
  [0.86, 0, 0.36, 0.096, 0.09],
  [1.02, 0.63, 0.12, 0.05, 1],
  [1.24, 0.94, 0.63, -0.06, 1],
  [1.38, 0.52, 0.83, -0.023, 1],
  [1.47, 0, 0.7, 0.085, 0.11],
  [1.52, 0, 0.7, 0.102, 0.11],
  [1.7, 0.72, 0.08, 0.028, 1],
  [1.99, 1.025, -0.14, -0.021, 1],
  [2.36, 1, 0, 0, 1],
];

export function cymbalClash() {
  const times: number[] = [];
  const frames: ReturnType<typeof pose>[] = [];
  const nod: number[] = [],
    eyes: number[] = [];
  for (let i = 1; i < beats.length; i++) {
    const a = beats[i - 1],
      b = beats[i];
    const steps = Math.ceil((b[0] - a[0]) * 60);
    for (let j = i === 1 ? 0 : 1; j <= steps; j++) {
      const t = j / steps;
      const ease = t * t * (3 - 2 * t);
      const [, spread, lift, pitch, blink] = a.map((v, k) => v + (b[k] - v) * ease);
      times.push(a[0] + t * (b[0] - a[0]));
      frames.push(pose(spread, lift));
      nod.push(...new Quaternion().setFromEuler(new Euler(pitch, 0, -pitch * 0.23)).toArray());
      eyes.push(1, blink, 1);
    }
  }
  const tracks = [
    new QuaternionKeyframeTrack('CymbalistHead.quaternion', times, nod),
    new VectorKeyframeTrack('CymbalistEyes.scale', times, eyes),
  ];
  for (const side of ['Left', 'Right']) {
    tracks.push(
      new QuaternionKeyframeTrack(
        side + 'Sleeve.quaternion',
        times,
        frames.flatMap((f) => f.upper.toArray()),
      ),
      new VectorKeyframeTrack(
        side + 'Cuff.position',
        times,
        frames.flatMap((f) => f.elbow.toArray()),
      ),
      new QuaternionKeyframeTrack(
        side + 'Cuff.quaternion',
        times,
        frames.flatMap((f) => f.fore.toArray()),
      ),
      new VectorKeyframeTrack(
        side + 'Cymbal.position',
        times,
        frames.flatMap((f) => f.plate.toArray()),
      ),
      new QuaternionKeyframeTrack(
        side + 'Cymbal.quaternion',
        times,
        frames.flatMap((f) => f.turn.toArray()),
      ),
    );
  }
  return new AnimationClip('CymbalClash', -1, tracks);
}
