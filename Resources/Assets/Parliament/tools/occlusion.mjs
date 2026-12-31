// Bake soft contact shadows into vertex colours once at build time. Orthographic
// depth samples from a Fibonacci sphere approximate diffuse sky visibility.
import { Vector3 } from 'three';

const size = 768;
const samples = 80;

export function shadeCreases(geometry) {
  const { position, normal, color } = geometry.attributes;
  const indices = geometry.index.array;
  geometry.computeBoundingSphere();
  const { center, radius } = geometry.boundingSphere;
  const scale = (size - 2) / (2 * radius);
  const depth = new Float32Array(size * size);
  const field = () => new Float32Array(position.count);
  const x = field(),
    y = field(),
    z = field(),
    light = field(),
    total = field();
  const point = new Vector3();
  const up = new Vector3(0, 1, 0);
  for (let k = 0; k < samples; k++) {
    const dir = new Vector3().setFromSphericalCoords(1, Math.acos(1 - (2 * (k + 0.5)) / samples), k * 2.39996323);
    const right = new Vector3().crossVectors(up, dir).normalize();
    const vertical = new Vector3().crossVectors(dir, right);
    for (let i = 0; i < position.count; i++) {
      point.fromBufferAttribute(position, i).sub(center).multiplyScalar(scale);
      x[i] = size / 2 + point.dot(right);
      y[i] = size / 2 + point.dot(vertical);
      z[i] = point.dot(dir);
    }
    depth.fill(-Infinity);
    for (let j = 0; j < indices.length; j += 3) {
      const a = indices[j],
        b = indices[j + 1],
        c = indices[j + 2];
      const ax = x[a],
        ay = y[a],
        bx = x[b] - ax,
        by = y[b] - ay,
        cx = x[c] - ax,
        cy = y[c] - ay;
      const determinant = bx * cy - by * cx;
      if (Math.abs(determinant) < 1e-6) continue;
      const left = Math.ceil(Math.min(ax, x[b], x[c])),
        rightEdge = Math.max(ax, x[b], x[c]);
      const top = Math.ceil(Math.min(ay, y[b], y[c])),
        bottom = Math.max(ay, y[b], y[c]);
      for (let v = top; v <= bottom; v++)
        for (let u = left; u <= rightEdge; u++) {
          const s = ((u - ax) * cy - (v - ay) * cx) / determinant;
          const t = ((v - ay) * bx - (u - ax) * by) / determinant;
          if (s < 0 || t < 0 || s + t > 1) continue;
          const pixel = v * size + u;
          depth[pixel] = Math.max(depth[pixel], (1 - s - t) * z[a] + s * z[b] + t * z[c]);
        }
    }
    for (let i = 0; i < position.count; i++) {
      const weight = Math.max(0, point.fromBufferAttribute(normal, i).dot(dir));
      total[i] += weight;
      if (depth[Math.round(y[i]) * size + Math.round(x[i])] <= z[i] + 1.2) light[i] += weight;
    }
  }
  for (let i = 0; i < color.count; i++) {
    const ambient = 0.28 + (0.72 * light[i]) / (total[i] || 1);
    color.setXYZ(i, color.getX(i) * ambient, color.getY(i) * ambient, color.getZ(i) * ambient);
  }
}
