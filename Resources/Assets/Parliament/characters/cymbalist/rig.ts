import { Quaternion, Vector3 } from 'three';

export const wrist = 3.88;
export const upperLength = 6.12;
export const foreLength = 7.2;

const up = new Vector3(0, 1, 0);
export const shoulder = new Vector3(5, 14.55, -6.4);

// Solve a two-link arm in the plane through the shoulder, wrist and
// outward elbow pole. The mirrored arm uses identical local transforms.
export function pose(aperture: number, lift: number) {
  const plate = new Vector3(4.74 * aperture, 9.38 + lift, 3.12);
  const turn = new Quaternion().setFromAxisAngle(up, -0.315 * aperture);
  const grip = new Vector3(wrist, 0, 0).applyQuaternion(turn).add(plate);
  const direction = grip.clone().sub(shoulder);
  const distance = direction.length();
  if (distance > upperLength + foreLength || distance < Math.abs(upperLength - foreLength))
    throw new Error('Cymbal beyond arm reach');
  direction.normalize();
  const along = (upperLength ** 2 - foreLength ** 2 + distance ** 2) / (2 * distance);
  const offset = Math.sqrt(Math.max(0, upperLength ** 2 - along ** 2));
  const pole = new Vector3(1, -0.84, 0).projectOnPlane(direction).normalize();
  const elbow = shoulder.clone().addScaledVector(direction, along).addScaledVector(pole, offset);
  return {
    plate,
    turn,
    elbow,
    upper: new Quaternion().setFromUnitVectors(up, elbow.clone().sub(shoulder).normalize()),
    fore: new Quaternion().setFromUnitVectors(up, grip.sub(elbow).normalize()),
  };
}
