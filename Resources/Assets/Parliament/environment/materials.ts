import {
  CanvasTexture,
  Color,
  MeshBasicMaterial,
  MeshStandardMaterial,
  RepeatWrapping,
  SRGBColorSpace,
  type Texture,
} from 'three';

type Paint = (x: number, y: number) => number;

// Tileable procedural finishes keep the set self-contained and reproducible.
function texture(seed: number, paint: Paint): Texture {
  const canvas = document.createElement('canvas');
  const n = (canvas.width = canvas.height = 512);
  const ctx = canvas.getContext('2d')!;
  const pixels = ctx.createImageData(n, n);
  for (let i = 0; i < n * n; i++) {
    seed = (Math.imul(1664525, seed) + 1013904223) | 0;
    const noise = seed / 2147483648;
    const value = paint((i % n) / n, Math.floor(i / n) / n) + 7 * noise;
    pixels.data.fill(value, 4 * i, 4 * i + 3);
    pixels.data[4 * i + 3] = 255;
  }
  ctx.putImageData(pixels, 0, 0);
  const result = new CanvasTexture(canvas);
  result.wrapS = result.wrapT = RepeatWrapping;
  result.anisotropy = 4;
  result.colorSpace = SRGBColorSpace;
  return result;
}

const wave = (x: number) => Math.sin(2 * Math.PI * x);

export function createMaterials() {
  const grain = texture(17, (x, y) => {
    const v = y + 0.017 * wave(x + y) + 0.008 * wave(3 * x - y) + 0.004 * wave(x + y * 6);
    return 199 + 12 * wave(6 * v) + 11 * wave(19 * v) + 8 * wave(42 * v + wave(3 * x)) + 5 * wave(123 * v);
  });
  const marble = texture(43, (x, y) => {
    const v = 2 * x - y + 0.16 * wave(x + y) + 0.03 * wave(7 * y + wave(3 * x));
    return 232 + 8 * wave(v) - 25 * Math.exp(-14 * Math.abs(wave(v * 2)));
  });
  const weave = texture(97, (x, y) => 220 + 10 * wave(x * 185) * wave(y * 175));
  weave.repeat.set(4, 4);
  const tuft = texture(83, (x, y) => {
    const a = Math.abs(wave(x + y));
    const b = Math.abs(wave(x - y));
    return 157 + 86 * Math.pow(a * b, 0.25) - 93 * Math.exp(-12 * (a * a + b * b));
  });
  const wood = (color: number) => new MeshStandardMaterial({ color, map: grain, roughness: 0.34 });
  const finish = (color: number, roughness = 0.5, metalness = 0) =>
    new MeshStandardMaterial({ color, roughness, metalness });
  const cloth = (color: number) => new MeshStandardMaterial({ color, map: weave, roughness: 0.96 });
  const stone = (color: number) => new MeshStandardMaterial({ color, map: marble, roughness: 0.5 });

  const upholstery = tuft.clone();
  upholstery.repeat.set(2, 2);
  return {
    throne: new MeshStandardMaterial({
      color: 0x163829,
      map: upholstery,
      bumpMap: upholstery,
      bumpScale: 0.16,
      roughness: 0.41,
    }),
    walnut: wood(0x723814),
    moulding: wood(0x955631),
    dark: wood(0x502818),
    inset: wood(0x51280f),
    brass: finish(0xc4862f, 0.2, 0.87),
    gilt: finish(0xe9a543, 0.39, 0.76),
    bronze: finish(0x976333, 0.39, 0.65),
    onyx: finish(0x201813),
    carpet: cloth(0x182b50),
    navy: cloth(0x071730),
    ribbon: cloth(0x6c1428),
    ivory: stone(0xffe9c9),
    travertine: stone(0xd6bc99),
    leather: finish(0x183e33, 0.41),
    blotter: finish(0x214c40, 0.6),
    tufted: new MeshStandardMaterial({
      color: 0x1f4536,
      map: tuft,
      bumpMap: tuft,
      bumpScale: 0.114,
      roughness: 0.365,
    }),
    emerald: new MeshStandardMaterial({ color: 0x007145, roughness: 0.18, emissive: 0x003519 }),
    paper: finish(0xffeac6, 0.86),
    kraft: finish(0xdba660, 0.83),
    opal: new MeshBasicMaterial({ color: new Color(1.55, 1.08, 0.69), toneMapped: false }),
    glass: new MeshBasicMaterial({ color: 0xfff8e7, toneMapped: false }),
    sky: new MeshBasicMaterial({ color: 0xdfe9ef, toneMapped: false }),
  };
}

export type Finishes = ReturnType<typeof createMaterials>;
