import { Group, LatheGeometry, Mesh, MeshStandardMaterial, TorusGeometry, Vector2 } from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { contactShadow } from '../environment/details';

// This example exhibit belongs to the preview desk. It stays out of the
// chamber geometry and the member's portable rig.
export function breakfastExhibit() {
  const exhibit = new Group();
  const shadow = contactShadow(0.61, 0.44);
  shadow.position.y = 0.001;
  exhibit.add(shadow);
  const plate = new LatheGeometry(
    [
      [0, 0],
      [0.124, 0],
      [0.172, 0.016],
      [0.19, 0.034],
      [0.185, 0.038],
      [0.154, 0.026],
      [0.124, 0.014],
      [0, 0.014],
    ].map(([r, h]) => new Vector2(r, h)),
    64,
  );
  exhibit.add(new Mesh(plate, new MeshStandardMaterial({ color: 0xfff1d4, roughness: 0.27 })));
  const rim = new Mesh(
    new TorusGeometry(0.187, 0.0028, 7, 64),
    new MeshStandardMaterial({ color: 0xe1ad4f, metalness: 0.72, roughness: 0.32 }),
  );
  rim.rotation.x = Math.PI / 2;
  rim.position.y = 0.037;
  exhibit.add(rim);
  const slice = new Mesh(
    new RoundedBoxGeometry(0.219, 0.038, 0.182, 3, 0.015),
    new MeshStandardMaterial({ color: 0x984019 }),
  );
  slice.position.y = 0.034;
  slice.rotation.y = 0.14;
  const crumb = new Mesh(
    new RoundedBoxGeometry(0.203, 0.007, 0.164, 2, 0.003),
    new MeshStandardMaterial({ color: 0xda873a }),
  );
  crumb.position.y = 0.018;
  const butter = new Mesh(
    new RoundedBoxGeometry(0.064, 0.019, 0.046, 3, 0.006),
    new MeshStandardMaterial({ color: 0xffd55c, roughness: 0.42 }),
  );
  butter.position.y = 0.031;
  butter.rotation.y = 0.31;
  slice.add(crumb, butter);
  exhibit.add(slice);
  return exhibit;
}
