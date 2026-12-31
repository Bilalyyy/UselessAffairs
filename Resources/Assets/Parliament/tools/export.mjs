import { Group } from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';
import { holloway } from '../characters/holloway';
import { pritchard } from '../characters/pritchard';
import { whitmore } from '../characters/whitmore';
import { seatedClips } from '../animation/seated';
import { impatient, sceptical, solemn } from '../animation/personalities';
import { shadeCreases } from './occlusion.mjs';

// Three's binary exporter reads Blobs through the browser FileReader API.
globalThis.FileReader ??= class {
  async readAsArrayBuffer(blob) {
    this.result = await blob.arrayBuffer();
    this.onloadend();
  }
};

export const models = {
  'sir-reginald-whitmore': { create: whitmore, profile: solemn },
  'margaret-holloway': { create: holloway, profile: impatient },
  'eleanor-pritchard': { create: pritchard, profile: sceptical },
};

export async function exportMember({ create, profile }) {
  const member = create();
  shadeCreases(member.geometry);
  // Keep the skeleton beside the mesh so both inherit the same station transform.
  const root = new Group();
  root.add(member, member.skeleton.bones[0]);
  const glb = await new GLTFExporter().parseAsync(root, {
    binary: true,
    animations: Object.values(seatedClips(profile)),
  });
  return new Uint8Array(glb);
}
