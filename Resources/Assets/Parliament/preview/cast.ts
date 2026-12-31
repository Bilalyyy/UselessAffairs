import type { Scene } from 'three';
import whitmore from '../../../../runtime/parliament-3d/sir-reginald-whitmore.glb';
import holloway from '../../../../runtime/parliament-3d/margaret-holloway.glb';
import pritchard from '../../../../runtime/parliament-3d/eleanor-pritchard.glb';
import { contactShadow } from '../environment/details';
import { stations, type Office } from '../stage';
import { breakfastExhibit } from './exhibit';
import { performer } from './performer';

// A fixed cast for the offline study. No office is baked into a member's GLB.
const seating = [
  { office: 'speaker', name: 'Sir Reginald Whitmore', asset: whitmore, hands: [-0.28, 0.28] },
  { office: 'motion', name: 'Margaret Holloway', asset: holloway, hands: [0.21] },
  { office: 'opposition', name: 'Eleanor Pritchard', asset: pritchard, hands: [0.14, -0.17] },
] as const;

type Member = Awaited<ReturnType<typeof performer>> & { name: string };
export async function seatMembers(scene: Scene) {
  const cast = new Map<Office | undefined, Member>();
  for (const { office, name, asset, hands } of seating) {
    const actor = await performer(asset, stations[office]);
    for (const x of hands) {
      const shade = contactShadow(0.42, 0.31);
      shade.position.set(x, office === 'speaker' ? 1.016 : 0.92, office === 'speaker' ? 0.73 : 0.66);
      actor.scene.add(shade);
    }
    if (office === 'motion') {
      const exhibit = breakfastExhibit();
      exhibit.position.set(-0.14, 0.919, 0.997);
      actor.scene.add(exhibit);
    }
    scene.add(actor.scene);
    cast.set(office, { name, ...actor });
  }
  return cast;
}
