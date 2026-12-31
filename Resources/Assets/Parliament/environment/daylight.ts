import {
  AdditiveBlending,
  DoubleSide,
  Mesh,
  MeshBasicMaterial,
  PlaneGeometry,
  CanvasTexture,
  type Scene,
} from 'three';

// A soft fan of light through the tall leaded windows. Fade the edges and
// the end of each shaft in texture space instead of a fullscreen fog pass.
export function daylight(scene: Scene) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 256;
  const ctx = canvas.getContext('2d')!;
  const pixels = ctx.createImageData(256, 256);
  for (let y = 0; y < 256; y++) {
    for (let x = 0; x < 256; x++) {
      const u = x / 255,
        v = y / 255;
      const slats = Math.pow(Math.cos(6 * Math.PI * u), 8);
      const falloff = Math.pow(1 - v, 1.8) * Math.pow(Math.sin(Math.PI * u), 0.65);
      const i = 4 * (256 * y + x);
      pixels.data.fill(255, i, i + 3);
      pixels.data[i + 3] = 255 * falloff * (1 - 0.69 * slats);
    }
  }
  ctx.putImageData(pixels, 0, 0);
  const rays = new PlaneGeometry(1.91, 9.5);
  const light = new MeshBasicMaterial({
    color: 0xffce88,
    map: new CanvasTexture(canvas),
    transparent: true,
    opacity: 0.24,
    blending: AdditiveBlending,
    toneMapped: false,
    depthWrite: false,
    side: DoubleSide,
  });
  for (const [x, z] of [
    [-5.24, -6.18],
    [-7.22, -4.08],
    [-8.08, -1.68],
  ]) {
    const shaft = new Mesh(rays, light);
    shaft.rotation.z = 0.94;
    shaft.position.set(x + 3.79, 3.54, z);
    scene.add(shaft);
  }
}
