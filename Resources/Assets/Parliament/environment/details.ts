import {
  AdditiveBlending,
  CanvasTexture,
  Mesh,
  MeshBasicMaterial,
  PlaneGeometry,
  PointLight,
  Sprite,
  SpriteMaterial,
  type Material,
} from 'three';
import type { Point } from '../stage';
import type { Workshop } from './workshop';

function falloff() {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 128;
  const ctx = canvas.getContext('2d')!;
  const fade = ctx.createRadialGradient(64, 64, 0, 64, 64, 64);
  fade.addColorStop(0, '#fff');
  fade.addColorStop(0.35, 'rgba(255,255,255,.55)');
  fade.addColorStop(1, 'rgba(255,255,255,0)');
  ctx.fillStyle = fade;
  ctx.fillRect(0, 0, 128, 128);
  return new CanvasTexture(canvas);
}

const glow = new SpriteMaterial({
  map: falloff(),
  color: 0xffaf48,
  blending: AdditiveBlending,
  opacity: 0.32,
  depthWrite: false,
  toneMapped: false,
});
const shade = new MeshBasicMaterial({
  map: glow.map,
  color: 0x100908,
  transparent: true,
  opacity: 0.78,
  depthWrite: false,
});
const plane = new PlaneGeometry();

export function contactShadow(width: number, depth: number) {
  const shadow = new Mesh(plane, shade);
  shadow.rotation.x = -Math.PI / 2;
  shadow.scale.set(width, depth, 1);
  return shadow;
}

export function shadow(w: Workshop, center: Point, width: number, depth: number) {
  w.part(plane, shade, center, [width, depth, 1], [-Math.PI / 2, 0, 0]);
}

export function lamp(w: Workshop, x: number, y: number, z: number, scale = 1, illuminate = false) {
  const m = w.m;
  w.post(m.bronze, [x, y + 0.025, z], 0.106 * scale, 0.05);
  w.post(m.brass, [x, y + 0.19 * scale, z], 0.034 * scale, 0.35 * scale);
  for (const dy of [0.082, 0.26, 0.325]) w.ball(m.brass, [x, y + dy * scale, z], 0.064 * scale, 0.041 * scale);
  const bulb: Point = [x, y + 0.48 * scale, z];
  w.ball(m.opal, bulb, 0.155 * scale);
  // Only the two reading lights need to illuminate surrounding furniture.
  if (illuminate) w.place(new PointLight(0xffc681, 1.74, 4), bulb);
  w.ball(m.brass, [x, y + 0.651 * scale, z], 0.036 * scale);
  const halo = new Sprite(glow);
  halo.scale.setScalar(1.35 * scale);
  w.place(halo, [x, bulb[1], z + 0.13 * scale]);
}

// All framed surfaces face local +Z.
export function frame(
  w: Workshop,
  trim: Material,
  x: number,
  y: number,
  z: number,
  width: number,
  height: number,
  edge: number,
) {
  for (const s of [-1, 1]) {
    w.box(trim, [x + (s * (width - edge)) / 2, y, z], [edge, height, edge]);
    w.box(trim, [x, y + (s * (height - edge)) / 2, z], [width, edge, edge]);
  }
}

export function panel(w: Workshop, x: number, y: number, z: number, width: number, height: number) {
  w.box(w.m.inset, [x, y, z], [width, height, 0.025]);
  frame(w, w.m.moulding, x, y, z + 0.022, width, height, 0.045);
  frame(w, w.m.bronze, x, y, z + 0.019, width - 0.13, height - 0.13, 0.014);
}

export function crest(w: Workshop, y: number, z: number) {
  const m = w.m.gilt;
  for (const side of [-1, 1]) w.box(m, [side * 0.6, y + 0.98, z], [1.39, 0.086, 0.06], -side * 0.46);
  w.ball(m, [0, y + 0.895, z], 0.072, 0.072, 0.044);
  for (const h of [0.7, 0.53, -0.36, -0.55]) {
    w.box(m, [0, y + h, z], [h === 0.7 || h === -0.55 ? 2.47 : 2.08, 0.104, 0.067]);
  }
  for (const x of [-0.8, -0.27, 0.27, 0.8]) w.box(m, [x, y + 0.085, z], [0.156, 0.66, 0.08]);
}
