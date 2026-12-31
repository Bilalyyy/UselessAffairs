import { Mesh, PointLight, type Scene } from 'three';
import { hatchDrive } from '../direction/hatch';
import asset from '../../../../runtime/parliament-3d/minister.glb';
import { stations } from '../stage';
import { contactShadow } from '../environment/details';
import { cabinetDrive, seatCymbalist } from '../direction/cabinet';
import cymbalist from '../../../../runtime/parliament-3d/cymbalist.glb';
import { loadAsset, placeAsset } from './performer';

export async function installMinister(chamber: Scene) {
  const { scene, animations } = await placeAsset(asset, stations.minister);
  const performer = await loadAsset(cymbalist);
  seatCymbalist(scene, performer.scene);
  const lamp = new PointLight(0xffb768, 0, 0.43);
  lamp.position.set(0, 1.503, 0.046);
  const key = new PointLight(0xfff2e1, 6, 3.02);
  key.position.set(-1.14, 2.08, 1.42);
  scene.add(key, lamp);
  for (const side of [-1, 1]) {
    const shade = contactShadow(0.34, 0.27);
    shade.position.set(side * 0.44, 1.079, 0.566);
    scene.add(shade);
  }
  chamber.add(scene);
  const hatch = hatchDrive(scene, animations, (level) => {
    lamp.intensity = 0.043 * level;
  });
  const cabinet = cabinetDrive(hatch, performer.scene, performer.animations);
  const head = scene.getObjectByName('MinisterHead');
  const grille = scene.getObjectByName('MinisterHead_VoiceGrille');
  const eyes = scene.getObjectByName('MinisterHead_Filament');
  if (!head || !(grille instanceof Mesh) || !(eyes instanceof Mesh)) throw new Error('Incomplete Minister head');
  const address = (pitch: number, light: number, voice: number) => {
    head.rotation.x = pitch;
    eyes.material.emissiveIntensity = light;
    grille.material.emissive.setRGB(0.07 * voice, 1.8 * voice, 3.2 * voice);
  };
  return { cabinet, address };
}
