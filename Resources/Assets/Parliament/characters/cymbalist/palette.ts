import { DoubleSide, MeshStandardMaterial } from 'three';
import { Assembly } from '../assembly';

export function wardrobe() {
  function finish(name: string, color: number, roughness = 0.86, metalness = 0, emissive = 0) {
    return new MeshStandardMaterial({ name, color, roughness, metalness, emissive, side: DoubleSide });
  }
  return {
    tunic: finish('Officer wool', 0x182044),
    seam: finish('Seam', 0x0c0d1c),
    braid: finish('Vermilion braid', 0xbb2720),
    brass: finish('Lathing', 0xe79d41, 0.245, 0.82),
    gold: finish('Polished edge', 0xffcd6d, 0.22, 0.74),
    leather: finish('Grip', 0x622f1e, 0.56),
    chestnut: finish('Chestnut', 0x502919),
    crown: finish('Crown', 0x40241c),
    honey: finish('Whiskers', 0xbd7741),
    biscuit: finish('Ruff', 0xe8ad6e),
    pale: finish('Guard hair', 0xffd79a),
    skin: finish('Muzzle', 0xc57c5b),
    nose: finish('Nose', 0xdc8a64, 0.59),
    fold: finish('Crease', 0x75372a),
    dark: finish('Liner', 0x2a100b),
    white: finish('Sclera', 0xeed3b8, 0.32),
    iris: finish('Amber', 0xaa5212, 0.31),
    pupil: finish('Pupil', 0x100704, 0.18),
    glint: finish('Catchlight', 0xffffff, 0.22, 0, 0xffedd5),
  };
}
export type Wardrobe = ReturnType<typeof wardrobe>;
export class Part extends Assembly<Wardrobe> {}
