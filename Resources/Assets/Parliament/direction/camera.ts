import { Euler, MathUtils, PerspectiveCamera, Quaternion, Vector3 } from 'three';
import type { Shot } from './views';

const { clamp, lerp } = MathUtils;

// A portrait display needs more vertical coverage to retain the benches.
// Keep the lens within bounds so tall screens don't distort the furniture.
export function verticalFov(fov: number, aspect: number) {
  return Math.min(74, fov * Math.max(1, Math.sqrt(1.55 / aspect)));
}

export class CameraDirector {
  readonly camera = new PerspectiveCamera(41, 1, 0.05, 40);
  private readonly facing = new Quaternion();
  private readonly offset = new Euler(0, 0, 0, 'YXZ');
  private baseFov: number;
  private minimumHorizontalFov: number;
  private zoom = 1;
  private transitionZoom = 1;
  private frame?: number;

  constructor(
    initial: Shot,
    private readonly render: (camera: PerspectiveCamera) => void,
  ) {
    this.camera.position.set(...initial.eye);
    this.camera.lookAt(...initial.focus);
    this.facing.copy(this.camera.quaternion);
    this.baseFov = initial.fov;
    this.minimumHorizontalFov = initial.minimumHorizontalFov ?? 0;
  }

  get moving() {
    return this.frame !== undefined;
  }

  resize(aspect: number) {
    this.camera.aspect = aspect;
    this.draw();
  }

  // Broadcast cuts and slow pushes follow the replay clock. They must not
  // leave a separate camera transition running when the viewer pauses.
  present(shot: Shot, scale: number) {
    if (this.frame !== undefined) cancelAnimationFrame(this.frame);
    this.frame = undefined;
    this.offset.set(0, 0, 0);
    this.zoom = 1;
    this.transitionZoom = scale;
    this.baseFov = shot.fov;
    this.minimumHorizontalFov = shot.minimumHorizontalFov ?? 0;
    this.camera.position.set(...shot.eye);
    this.camera.lookAt(...shot.focus);
    this.facing.copy(this.camera.quaternion);
    this.draw();
  }

  moveTo(shot: Shot, animate: boolean, path: 'arc' | 'dolly' = 'arc') {
    if (!animate) return this.present(shot, 1);
    if (this.frame !== undefined) cancelAnimationFrame(this.frame);
    const camera = this.camera;
    const from = camera.position.clone();
    const to = new Vector3(...shot.eye);
    const lift = path === 'dolly' ? 0 : Math.min(1.05, from.distanceTo(to) * 0.2);
    const view = camera.quaternion.clone();
    const initialFov = this.baseFov;
    const initialMinimum = this.minimumHorizontalFov;
    const initialZoom = this.effectiveZoom;
    this.offset.set(0, 0, 0);
    this.zoom = 1;
    camera.position.copy(to);
    camera.lookAt(...shot.focus);
    const target = camera.quaternion.clone();
    const start = performance.now();
    const update = (now: number) => {
      const t = clamp((now - start) / 900, 0, 1);
      const eased = t * t * (3 - 2 * t);
      camera.position.lerpVectors(from, to, eased);
      // Clear the lectern when crossing the central aisle.
      camera.position.y += Math.sin(Math.PI * t) * lift;
      this.facing.slerpQuaternions(view, target, eased);
      this.minimumHorizontalFov = lerp(initialMinimum, shot.minimumHorizontalFov ?? 0, eased);
      this.baseFov = lerp(initialFov, shot.fov, eased);
      this.transitionZoom = lerp(initialZoom, 1, eased);
      this.draw();
      this.frame = t < 1 ? requestAnimationFrame(update) : undefined;
    };
    update(start);
  }

  // Manual offsets are relative to the moving camera, including during a transition.
  adjust(dx: number, dy: number, scale = 1) {
    this.offset.x = clamp(this.offset.x + dy, -0.42, 0.49);
    this.offset.y = clamp(this.offset.y + dx, -0.98, 0.98);
    this.zoom = clamp(this.zoom * scale, 0.53, 1.12);
    this.draw();
  }

  private get effectiveZoom() {
    return clamp(this.zoom * this.transitionZoom, 0.53, 1.12);
  }

  private draw() {
    this.camera.quaternion.setFromEuler(this.offset).premultiply(this.facing);
    // Keep both hands in frame in portrait orientation, before manual zoom.
    const halfWidth = Math.tan(MathUtils.degToRad(this.minimumHorizontalFov / 2));
    const fitted = MathUtils.radToDeg(2 * Math.atan(halfWidth / this.camera.aspect));
    this.camera.fov =
      Math.max(verticalFov(this.baseFov, this.camera.aspect), Math.min(74, fitted)) * this.effectiveZoom;
    this.camera.updateProjectionMatrix();
    this.render(this.camera);
  }
}
