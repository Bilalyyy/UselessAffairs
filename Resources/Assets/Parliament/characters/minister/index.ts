import { AnimationClip, Group, QuaternionKeyframeTrack, Vector3, Quaternion } from 'three';
import { cabinet } from './cabinet';
import { Assembly, finishes, sides } from './foundry';
import { breastplate, door, hatchAngle, hinges, mount } from './hatch';
import { head, neck } from './head';
import { arms, lowerBody } from './limbs';

export function minister() {
  const materials = finishes();
  const body = new Assembly(materials);
  lowerBody(body);
  breastplate(body);
  neck(body);
  arms(body);
  const interior = new Assembly(materials);
  cabinet(interior);
  const root = new Group();
  root.name = 'Minister';
  root.scale.setScalar(0.01);
  root.add(body.finish('Chassis'), head(new Assembly(materials)), interior.finish('Cabinet'), mount());
  for (const side of sides) root.add(door(new Assembly(materials), side));
  return root;
}

// One reversible clip, sampled by both the gallery and standalone viewers.
export function openHatch() {
  const duration = 1.2;
  const intervals = 24;
  const times = Array.from({ length: intervals + 1 }, (_, i) => (duration * i) / intervals);
  const up = new Vector3(0, 1, 0);
  return new AnimationClip(
    'OpenHatch',
    duration,
    sides.map(
      (side, index) =>
        new QuaternionKeyframeTrack(
          hinges[index] + '.quaternion',
          times,
          times.flatMap((t) => new Quaternion().setFromAxisAngle(up, side * hatchAngle(t / duration)).toArray()),
        ),
    ),
  );
}
