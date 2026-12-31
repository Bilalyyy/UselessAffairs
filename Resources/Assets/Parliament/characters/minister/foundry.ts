import { DoubleSide, MeshStandardMaterial } from 'three';
import { Assembly as RigidAssembly } from '../assembly';
export { samples, section, shell, sides } from '../assembly';

function finish(name: string, color: number, metalness: number, roughness: number, emissive = 0) {
  return new MeshStandardMaterial({ name, color, metalness, roughness, emissive, side: DoubleSide });
}

export function finishes() {
  return {
    ivory: finish('Porcelain', 0xffe5cb, 0.16, 0.18),
    gold: finish('Gilt', 0xffbf54, 0.78, 0.24),
    bronze: finish('Burnished brass', 0xa5672b, 0.74, 0.32),
    navy: finish('Midnight enamel', 0x26325b, 0.17, 0.39),
    steel: finish('Gunmetal', 0x343441, 0.75, 0.29),
    black: finish('Gasket', 0x100f16, 0.3, 0.43),
    walnut: finish('Walnut', 0x6a351d, 0.12, 0.48),
    hide: finish('Bottle green', 0x1b3931, 0.18, 0.45),
    dial: finish('Parchment', 0xf0ca8b, 0.1, 0.44),
    iris: finish('Optic', 0x1382b2, 0.43, 0.23, 0x006ab5),
    blue: finish('Filament', 0x9cefff, 0, 0.18, 0x47cbff),
    bulb: finish('Lamp', 0xffce7a, 0, 0.26, 0xffa336),
  };
}

export class Assembly extends RigidAssembly<ReturnType<typeof finishes>> {}
