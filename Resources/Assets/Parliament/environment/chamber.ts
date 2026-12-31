import {
  Color,
  DirectionalLight,
  Fog,
  HemisphereLight,
  PMREMGenerator,
  PointLight,
  Scene,
  type WebGLRenderer,
} from 'three';
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js';
import { architecture } from './architecture';
import { daylight } from './daylight';
import type { DeskHeights } from '../stage';
import { furniture } from './furniture';
import { galleries, publicGallery } from './gallery';
import { createMaterials } from './materials';
import { Workshop } from './workshop';

export function createChamber(renderer: WebGLRenderer, desks?: DeskHeights) {
  const scene = new Scene();
  scene.background = new Color(0x26170f);
  scene.fog = new Fog(0xe6b06c, 9, 60);
  const w = new Workshop(createMaterials());
  architecture(w);
  galleries(w);
  publicGallery(w);
  furniture(w, desks);
  scene.add(w.finish());
  daylight(scene);

  scene.environmentIntensity = 0.19;

  const sun = new DirectionalLight(0xffe3bf, 3.15);
  sun.position.set(-6.3, 7.23, -2.3);
  sun.target.position.set(1, 0, -4.6);
  sun.castShadow = true;
  Object.assign(sun.shadow.camera, { left: -10, right: 10, top: 10, bottom: -10, near: 0.1, far: 26 });
  sun.shadow.camera.updateProjectionMatrix();
  sun.shadow.mapSize.set(2048, 2048);
  sun.shadow.bias = -0.00035;
  sun.shadow.normalBias = 0.016;
  sun.shadow.radius = 3;
  sun.shadow.autoUpdate = false;
  scene.add(sun, sun.target, new HemisphereLight(0xfff2e5, 0x916455, 0.29));
  const fill = new DirectionalLight(0xc8deff, 0.36);
  fill.position.set(0, 3, 6);
  scene.add(fill);
  const skylight = new PointLight(0xffdaa6, 19, 12);
  skylight.position.set(-3.5, 5.6, -1.4);
  scene.add(skylight);
  const rearLight = new PointLight(0xffdcaa, 11, 9);
  rearLight.position.set(1.8, 3.4, 4.9);
  scene.add(rearLight);

  // A restored WebGL context has lost both GPU-generated maps. The canvas
  // textures recover automatically, but these two must be rendered again.
  let reflection: ReturnType<PMREMGenerator['fromScene']> | undefined;
  function refreshLighting() {
    const lightbox = new RoomEnvironment();
    const generator = new PMREMGenerator(renderer);
    try {
      reflection?.dispose();
      reflection = generator.fromScene(lightbox, 0.04);
      scene.environment = reflection.texture;
      sun.shadow.needsUpdate = true;
    } finally {
      generator.dispose();
      lightbox.dispose();
    }
  }
  refreshLighting();
  return { scene, refreshLighting };
}
