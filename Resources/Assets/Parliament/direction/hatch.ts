import { AnimationMixer, LoopOnce, type Object3D, type AnimationClip } from 'three';

// Sample one paused action in both directions, even if the visitor reverses
// the doors mid-swing. The light follows the mechanism, not a separate timer.
export function hatchDrive(
  scene: Object3D,
  animations: AnimationClip[],
  illuminate: (intensity: number) => void,
) {
  const clip = animations.find((clip) => clip.name === 'OpenHatch');
  if (!clip) throw new Error('Missing hatch animation');
  const mixer = new AnimationMixer(scene);
  const action = mixer.clipAction(clip).setLoop(LoopOnce, 1).play();
  action.clampWhenFinished = true;
  action.paused = true;
  let target = 0;
  function sample(time: number) {
    if (time === action.time) return;
    action.time = time;
    mixer.update(0);
    illuminate(Math.min(1, time * 2));
  }
  return {
    duration: clip.duration,
    present(seconds: number) {
      sample(Math.min(clip.duration, Math.max(0, seconds)));
    },
    get targetOpen() {
      return target > 0;
    },
    get moving() {
      return action.time !== target;
    },
    toggle() {
      target = target ? 0 : clip.duration;
    },
    finish() {
      sample(target);
    },
    update(seconds: number) {
      const delta = target - action.time;
      const remaining = Math.abs(delta);
      sample(remaining <= seconds ? target : action.time + Math.sign(delta) * seconds);
      // Pass any time beyond this stop to the next cue in the same frame.
      return Math.max(0, seconds - remaining);
    },
  };
}
