import { Bone, Skeleton, Vector3 } from 'three';
import type { Point } from '../stage';

// Shared seated bind pose in centimetres. Left and right belong to the member.
// Only the root is placed by the stage. Neither joints nor clips know the office.
const pose = {
  pelvis: [0, 68, 5],
  spine: [0, 82, 8],
  chest: [0, 108, 9],
  neck: [0, 134, 10],
  head: [0, 144, 12],
  jaw: [0, 156, 22],
  eyelidR: [-8, 172, 30.4],
  eyelidL: [8, 172, 30.4],
  armR: [-38, 130, 10],
  forearmR: [-44, 106, 32],
  handR: [-30, 108, 68],
  armL: [38, 130, 10],
  forearmL: [44, 106, 32],
  handL: [30, 108, 68],
  thighR: [-14, 68, 10],
  shinR: [-15, 56, 39],
  footR: [-15, 10, 33],
  thighL: [14, 68, 10],
  shinL: [15, 56, 39],
  footL: [15, 10, 33],
} satisfies Record<string, Point>;
export type Joint = keyof typeof pose;
export const joints = Object.keys(pose) as Joint[];
const parent: Record<Joint, Joint | null> = {
  pelvis: null,
  spine: 'pelvis',
  chest: 'spine',
  neck: 'chest',
  head: 'neck',
  jaw: 'head',
  eyelidL: 'head',
  eyelidR: 'head',
  armR: 'chest',
  forearmR: 'armR',
  handR: 'forearmR',
  armL: 'chest',
  forearmL: 'armL',
  handL: 'forearmL',
  thighR: 'pelvis',
  shinR: 'thighR',
  footR: 'shinR',
  thighL: 'pelvis',
  shinL: 'thighL',
  footL: 'shinL',
};

export function seatedSkeleton() {
  const bones = joints.map((name) => {
    const bone = new Bone();
    bone.name = name;
    bone.position.set(...pose[name]).multiplyScalar(0.01);
    return bone;
  });
  for (const [i, name] of joints.entries()) {
    const ancestor = parent[name];
    if (!ancestor) continue;
    const previous = bones[joints.indexOf(ancestor)];
    bones[i].position.sub(new Vector3(...pose[ancestor]).multiplyScalar(0.01));
    previous.add(bones[i]);
  }
  bones[0].updateMatrixWorld(true);
  return new Skeleton(bones);
}
