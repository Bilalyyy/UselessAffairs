import { AnimationMixer, LoopOnce, Mesh, MeshStandardMaterial } from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import type { Station } from '../stage';

// The preview plays the exported asset, so an external viewer receives the
// same armature, materials and motion as the chamber.
export async function performer(bytes: Uint8Array<ArrayBuffer>, station: Station) {
  const buffer =
    bytes.byteLength === bytes.buffer.byteLength
      ? bytes.buffer
      : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
  const { scene, animations } = await new GLTFLoader().parseAsync(buffer, '');
  scene.position.set(...station.origin);
  scene.rotation.y = station.yaw;
  scene.traverse((object) => {
    if (!(object instanceof Mesh)) return;
    object.receiveShadow = true;
    if (object.material.name === 'matte') tailor(object.material);
  });
  const mixer = new AnimationMixer(scene);
  function action(name: string) {
    const clip = animations.find((clip) => clip.name === name);
    if (!clip) throw new Error('Missing animation ' + name);
    return mixer.clipAction(clip);
  }
  const listen = action('Listening');
  const speak = action('Speaking').setLoop(LoopOnce, 1);
  return { scene, mixer, listen, speak };
}

// Use bind-pose coordinates so fine fibres stay attached during deformation.
// The standalone asset keeps standard glTF materials for other renderers.
function tailor(material: MeshStandardMaterial) {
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
      diffuseColor.rgb *= 1. + detail * ((0.09+0.58*wool)*fibre + 0.17*wool*weave);
      `,
      );
  };
}
