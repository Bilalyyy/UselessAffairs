import { ACESFilmicToneMapping, PCFShadowMap, WebGLRenderer, type Object3D, type Scene } from 'three';
import { DebatePlayer, type Debate } from '../debate/player';
import { roster, desksFor, handContacts, resolveCast, seats, type Cast, type MemberID } from './roster';
import { contactShadow } from '../environment/details';
import { seatMembers, type SeatedMembers } from './cast';
import { portraitRenderer } from './portrait';
import { installMinister } from './minister';
import { createChamber } from '../environment/chamber';
import type { CameraDirector } from '../direction/camera';

export interface Sitting extends Debate {
  readonly cast: Cast;
}

function arrangeMembers(scene: Scene, cast: SeatedMembers, exhibit?: () => Object3D) {
  for (const seat of seats) {
    const actor = cast[seat];
    for (const point of handContacts(actor.id)) {
      const shade = contactShadow(0.42, 0.31);
      shade.position.set(...point);
      actor.scene.add(shade);
    }
    scene.add(actor.scene);
  }
  if (exhibit) {
    const prop = exhibit();
    prop.position.set(-0.14, roster[cast.motion.id].desk + 0.005, 1.055);
    cast.motion.scene.add(prop);
  }
}

export type LoadAsset = (
  id: MemberID | 'minister' | 'cymbalist',
  signal: AbortSignal,
) => Promise<Uint8Array<ArrayBuffer>>;

// Both the public player and the rehearsal use the same rig, clock and staging.
// The host supplies asset bytes. The scene never reads a URL or a case file.
export async function prepareStage(
  canvas: HTMLCanvasElement,
  sitting: Sitting,
  load: LoadAsset,
  exhibit?: () => Object3D,
) {
  const ids = resolveCast(sitting.cast);
  const player = new DebatePlayer(sitting);
  const request = new AbortController();
  const [cast, robot, monkey] = await Promise.all([
    seatMembers(ids, load, request),
    load('minister', request.signal),
    load('cymbalist', request.signal),
  ]).catch((error) => {
    request.abort();
    throw error;
  });
  const renderer = new WebGLRenderer({ canvas, antialias: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  renderer.toneMapping = ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.16;
  const { scene, refreshLighting } = createChamber(renderer, desksFor(ids));
  arrangeMembers(scene, cast, exhibit);
  const minister = await installMinister(scene, robot, monkey);
  const render = portraitRenderer(renderer, scene);
  function fit(director: CameraDirector) {
    const { clientWidth: width, clientHeight: height } = canvas;
    if (!width || !height) return;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.5, Math.sqrt(2500000 / (width * height))));
    renderer.setSize(width, height, false);
    director.resize(width / height);
  }
  return { cast, player, minister, render, fit, refreshLighting };
}
