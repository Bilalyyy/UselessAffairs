import { minister, openHatch } from '../characters/minister';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import { cymbalist } from '../characters/cymbalist';
import { cymbalClash } from '../animation/cymbalist';
import { Group, BufferAttribute } from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';
import { holloway } from '../characters/holloway';
import { pritchard } from '../characters/pritchard';
import { whitmore } from '../characters/whitmore';
import { pennington, blackwell, ashford, fairchild, langley, finch, beckett } from '../characters/members';
import { seatedClips } from '../animation/seated';
import {
  impatient,
  sceptical,
  solemn,
  methodical,
  literal,
  frugal,
  genial,
  executive,
  apprehensive,
  decisive,
} from '../animation/personalities';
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
  'arthur-pennington': { create: pennington, profile: methodical },
  'edmund-blackwell': { create: blackwell, profile: literal },
  'beatrice-ashford': { create: ashford, profile: frugal },
  'winston-fairchild': { create: fairchild, profile: genial },
  'victoria-langley': { create: langley, profile: executive },
  'harold-finch': { create: finch, profile: apprehensive },
  'florence-beckett': { create: beckett, profile: decisive },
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

async function exportRigid(root, clip) {
  // Bake each rigid assembly independently. A closed hatch must never
  // leave a permanent shadow on the contents of the compartment.
  root.traverse((part) => {
    if (part.isMesh) return;
    const meshes = part.children.filter(
      (mesh) => mesh.isMesh && !mesh.material.emissive.getHex() && !mesh.geometry.hasAttribute('color'),
    );
    if (!meshes.length) return;
    const geometry = mergeGeometries(meshes.map((mesh) => mesh.geometry));
    const colors = new Float32Array(geometry.attributes.position.count * 3).fill(1);
    geometry.setAttribute('color', new BufferAttribute(colors, 3));
    shadeCreases(geometry);
    let offset = 0;
    for (const mesh of meshes) {
      const size = mesh.geometry.attributes.position.count * 3;
      mesh.geometry.setAttribute('color', new BufferAttribute(colors.slice(offset, offset + size), 3));
      mesh.material.vertexColors = true;
      offset += size;
    }
  });
  return new Uint8Array(
    await new GLTFExporter().parseAsync(root, {
      binary: true,
      animations: [clip],
    }),
  );
}

export function exportMinister() {
  return exportRigid(minister(), openHatch());
}

export function exportCymbalist() {
  return exportRigid(cymbalist(), cymbalClash());
}
