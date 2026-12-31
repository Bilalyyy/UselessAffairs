import { Group } from 'three';
import { Part, type Wardrobe } from './palette';
import { foreLength, upperLength, pose, shoulder } from './rig';

const radius = 6.65;

// Local X points out of the bronze bell towards the palm. The lip at
// X = 0 is the contact plane. The two instruments share the same profile.
function cymbal(p: Part) {
  const m = p.m;
  function depth(r: number) {
    return 0.13 + 1.16 * Math.exp(-r * r * 0.36) + 0.72 * (1 - (r / radius) ** 2) + 0.003 * Math.sin(r * 27);
  }
  for (const offset of [0, -0.085]) {
    p.surface(m.brass, 72, 104, (u, v) => {
      const r = 0.11 + (radius - 0.11) * v,
        a = u * Math.PI * 2;
      return [depth(r) + offset, r * Math.sin(a), r * Math.cos(a)];
    });
  }
  for (const r of [1.77, 2.11, 3.43, 5.52, 6.59]) {
    const rim = r === 6.59;
    const ring = Array.from({ length: 48 }, (_, i): [number, number, number] => {
      const angle = (i * Math.PI) / 24;
      return [rim ? 0.088 : depth(r), r * Math.sin(angle), r * Math.cos(angle)];
    });
    p.pipe(m.gold, rim ? 0.088 : 0.027, ring, true);
  }
  p.shaft(m.gold, [1.73, 0, 0], [2.29, 0, 0], 0.61);
}

function grip(p: Part) {
  const m = p.m;
  p.box(m.leather, [2.26, -0.38, 0], [0.36, 4.26, 1.49], 0.16);
  p.shaft(m.gold, [2.36, -1.94, 0], [2.49, -1.94, 0], 0.31);
  p.oval(m.gold, [2.265, -1.94, 0.75], [0.23, 0.23, 0.084]);
  p.pipe(m.leather, 0.25, [
    [2.37, -1.4, 0],
    [2.96, -1.25, 0],
    [3.07, 0.29, 0],
    [2.86, 1.16, 0],
    [2.29, 1.29, 0],
  ]);
  p.oval(m.chestnut, [3.98, 0.06, -0.11], [1.32, 1.45, 1.16]);
  for (let i = 0; i < 4; i++) {
    const y = 0.88 - i * 0.55;
    const reach = i === 3 ? 0.32 : 0;
    p.pipe(m.skin, 0.318, [
      [4.35, y - 0.1, 0.42],
      [3.67, y, 0.95],
      [2.85 + reach, y - 0.06, 0.96],
      [2.67 + reach, y - 0.18, 0.63],
    ]);
  }
  p.oval(m.skin, [3.16, 1.22, 0.47], [0.93, 0.42, 0.54], -0.24);
}

export function arms(materials: Wardrobe) {
  const upper = new Part(materials),
    fore = new Part(materials),
    hand = new Part(materials);
  const m = materials;
  // Both sleeves extend along +Y from the joint. Round seams cover the
  // articulation while allowing each rigid link to swing independently.
  upper.oval(m.tunic, [0, 0.41, 0], [1.88, 2.08, 1.97]);
  upper.shaft(m.tunic, [0, 0.21, 0], [0, upperLength, 0], 1.9, 1.6);
  upper.oval(m.tunic, [0, upperLength, 0], [1.62, 1.62, 1.62]);
  fore.shaft(m.tunic, [0, 0, 0], [0, foreLength, 0], 1.59, 1.48);
  fore.shaft(m.seam, [0, foreLength - 1.91, 0], [0, foreLength, 0], 1.68, 1.61);
  for (const d of [0.1, 1.77])
    fore.shaft(m.braid, [0, foreLength - d - 0.14, 0], [0, foreLength - d + 0.03, 0], 1.685);
  fore.oval(m.gold, [1.62, foreLength - 0.91, 0], [0.26, 0.35, 0.35]);
  cymbal(hand);
  grip(hand);
  const rest = pose(1, 0);
  const sleeve = upper.finish('RightSleeve');
  sleeve.position.copy(shoulder);
  sleeve.quaternion.copy(rest.upper);
  const cuff = fore.finish('RightCuff');
  cuff.position.copy(rest.elbow);
  cuff.quaternion.copy(rest.fore);
  const plate = hand.finish('RightCymbal');
  plate.position.copy(rest.plate);
  plate.quaternion.copy(rest.turn);
  const right = new Group();
  right.name = 'RightArm';
  right.add(sleeve, cuff, plate);
  // Share the meshes while keeping independently addressable joints.
  const left = right.clone();
  left.scale.x = -1;
  left.traverse((node) => {
    node.name = node.name.replace(/^Right/, 'Left');
  });
  return [left, right];
}
