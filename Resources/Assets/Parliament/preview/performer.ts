import { AnimationMixer, LoopOnce, Mesh, MeshStandardMaterial } from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { AnimationDirector } from '../direction/animation';
import type { Station } from '../stage';
import { roster, type MemberID } from './roster';
import type { IndignationSounds } from '../audio/indignation';

// The preview plays the exported asset, so an external viewer receives the
// same armature, materials and motion as the chamber.
export async function loadAsset(bytes: Uint8Array<ArrayBuffer>) {
  const buffer =
    bytes.byteLength === bytes.buffer.byteLength
      ? bytes.buffer
      : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
  return new GLTFLoader().parseAsync(buffer, '');
}

export async function placeAsset(bytes: Uint8Array<ArrayBuffer>, station: Station) {
  const { scene, animations } = await loadAsset(bytes);
  scene.position.set(...station.origin);
  scene.rotation.y = station.yaw;
  return { scene, animations };
}

export async function performer(bytes: Uint8Array<ArrayBuffer>, station: Station, id: MemberID) {
  const { name } = roster[id];
  const { scene, animations } = await placeAsset(bytes, station);
  // A stale or mislabelled model must never speak under another member's name.
  if (!scene.getObjectByName(name.replaceAll(' ', '_'))) {
    throw new Error('Portrait does not match ' + name);
  }
  scene.traverse((object) => {
    if (!(object instanceof Mesh)) return;
    object.receiveShadow = true;
    if (object.material.name === 'matte' || object.material.name === 'check') tailor(object.material);
  });
  const mixer = new AnimationMixer(scene);
  function action(name: string) {
    const clip = animations.find((clip) => clip.name === name);
    if (!clip) throw new Error('Missing animation ' + name);
    return mixer.clipAction(clip);
  }
  const listen = action('Listening');
  const gestures = {
    speaking: action('Speaking').setLoop(LoopOnce, 1),
    indignation: action('Indignation').setLoop(LoopOnce, 1),
  };
  function busy() {
    return gestures.speaking.isRunning() || gestures.indignation.isRunning();
  }
  function play(gesture: keyof typeof gestures) {
    if (!busy()) gestures[gesture].reset().play();
  }
  const animation = new AnimationDirector(mixer, { listening: listen, ...gestures });
  function indignationTime() {
    return gestures.indignation.isScheduled() ? gestures.indignation.time : 0;
  }
  function rehearse(seconds: number, effects: Pick<IndignationSounds, 'advance'>) {
    const previous = indignationTime();
    mixer.update(seconds);
    const current = indignationTime();
    if (current > previous) effects.advance(id, previous, current);
  }
  const indignationDuration = gestures.indignation.getClip().duration;
  return { id, name, scene, mixer, listen, busy, play, animation, indignationTime, indignationDuration, rehearse };
}

// Use bind-pose coordinates so fine fibres stay attached during deformation.
// The standalone asset keeps standard glTF materials for other renderers.
function tailor(material: MeshStandardMaterial) {
  if (material.name === 'check') material.defines = { ...material.defines, MINISTRY_CHECK: 1 };
  material.onBeforeCompile = (shader) => {
    shader.vertexShader =
      'varying vec3 cloth;\n' +
      shader.vertexShader.replace('#include <begin_vertex>', '#include <begin_vertex>\n cloth=position;');
    shader.fragmentShader =
      'varying vec3 cloth;\n' +
      shader.fragmentShader.replace(
        '#include <color_fragment>',
        `
      #include <color_fragment>
      vec2 thread = (cloth.xy + cloth.z * vec2(0.48,0.73))*540.;
      float wool = 1. - smoothstep(0.08,0.23,max(diffuseColor.b,diffuseColor.r));
      float detail = 1. - smoothstep(1.,3.,length(fwidth(thread)));
      float fibre = fract(52.982 * fract(dot(floor(thread),vec2(0.06711,0.00584)))) - 0.5;
      float weave = cos(thread.x*1.8 + thread.y) * cos(thread.y*1.8 - thread.x);
      // Rust-coloured wool carries a narrow overcheck in the weave.
      #ifdef MINISTRY_CHECK
        vec2 repeatAt = (cloth.xy + cloth.z * vec2(.18,.21)) / .075;
        vec2 stripe=abs(fract(repeatAt + .5)-.5);
        float checkLine = 1.-smoothstep(.01,.046,min(stripe.x,stripe.y));
        diffuseColor.rgb += vec3(.21,.108,.043)*checkLine*detail;
      #endif
      diffuseColor.rgb *= 1. + detail * ((0.09+0.58*wool)*fibre + 0.17*wool*weave);
      `,
      );
  };
}
