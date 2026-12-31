import { AnimationMixer, LoopOnce, type AnimationClip, type Object3D } from 'three';
import type { hatchDrive } from './hatch';

// Both files use metres at the scene boundary. The attachment itself
// inherits the Minister's centimetre scale, so compensate exactly once.
export function seatCymbalist(minister: Object3D, performer: Object3D) {
  const mount = minister.getObjectByName('CymbalistMount');
  if (!mount) throw new Error('Missing cymbalist mount');
  if (performer.parent) throw new Error('Cymbalist already seated');
  mount.add(performer);
  performer.scale.multiplyScalar(100);
}

export function cabinetDrive(hatch: ReturnType<typeof hatchDrive>, scene: Object3D, animations: AnimationClip[]) {
  const clip = animations.find((c) => c.name === 'CymbalClash');
  if (!clip) throw new Error('Missing cymbal animation');
  const mixer = new AnimationMixer(scene);
  const action = mixer.clipAction(clip).setLoop(LoopOnce, 1);
  // A partial closing followed by a reversal is still the same reveal.
  let revealed = hatch.targetOpen && !hatch.moving;
  scene.visible = hatch.targetOpen || hatch.moving;
  function ready() {
    return hatch.targetOpen && !hatch.moving && !action.isRunning();
  }
  function clash() {
    if (ready()) action.reset().play();
  }
  return {
    get targetOpen() {
      return hatch.targetOpen;
    },
    get moving() {
      return hatch.moving || action.isRunning();
    },
    get ready() {
      return ready();
    },
    // The opening address borrows the cabinet without changing the
    // visitor's chosen hatch position. finish() restores manual operation.
    present(seconds: number) {
      hatch.present(seconds);
      scene.visible = seconds > 0;
      const elapsed = seconds - hatch.duration;
      if (elapsed >= 0 && elapsed < clip.duration) {
        action.play();
        action.time = elapsed;
        mixer.update(0);
      } else {
        action.stop();
      }
    },
    toggle: hatch.toggle,
    clash,
    finish() {
      hatch.finish();
      revealed = hatch.targetOpen;
      scene.visible = revealed;
      action.stop();
    },
    update(seconds: number) {
      const afterOpening = hatch.update(seconds);
      scene.visible = hatch.targetOpen || hatch.moving;
      if (!scene.visible) {
        revealed = false;
        action.stop();
      } else if (!revealed && !hatch.moving) {
        revealed = true;
        clash();
        mixer.update(afterOpening);
      } else if (action.isRunning()) {
        mixer.update(seconds);
      }
    },
  };
}
