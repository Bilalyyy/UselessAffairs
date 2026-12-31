import { ACESFilmicToneMapping, PCFShadowMap, WebGLRenderer } from 'three';
import { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { createChamber } from '../environment/chamber';

const canvas = document.querySelector('canvas')!;
const nav = document.querySelector('nav')!;
const notice = document.querySelector<HTMLElement>('#notice')!;

function open() {
  const renderer = new WebGLRenderer({ canvas, antialias: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  renderer.toneMapping = ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.16;
  const { scene, refreshLighting } = createChamber(renderer);
  const director = new CameraDirector(shots[0], (camera) => renderer.render(scene, camera));
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  let current = 0;
  function choose(index: number) {
    current = index;
    buttons.forEach((button, i) => button.setAttribute('aria-pressed', String(i === index)));
    director.moveTo(shots[index], !reducedMotion.matches);
  }
  const buttons = shots.map((shot, i) => {
    const btn = document.createElement('button');
    btn.textContent = shot.name;
    btn.setAttribute('aria-pressed', String(i === 0));
    btn.onclick = () => choose(i);
    nav.append(btn);
    return btn;
  });

  // No permanent animation loop. Draw only for input, transitions and resize.
  let drag: { id: number; x: number; y: number } | undefined;
  canvas.addEventListener('pointerdown', (event) => {
    if (!event.isPrimary || event.button !== 0) return;
    canvas.setPointerCapture(event.pointerId);
    drag = { id: event.pointerId, x: event.clientX, y: event.clientY };
  });
  canvas.addEventListener('pointermove', (event) => {
    if (!drag || event.pointerId !== drag.id) return;
    const radians = (director.camera.fov * Math.PI) / (180 * canvas.clientHeight);
    director.adjust((event.clientX - drag.x) * radians, (event.clientY - drag.y) * radians);
    drag.x = event.clientX;
    drag.y = event.clientY;
  });
  canvas.addEventListener('lostpointercapture', () => {
    drag = undefined;
  });
  canvas.addEventListener(
    'wheel',
    (event) => {
      if (event.ctrlKey) return;
      event.preventDefault();
      director.adjust(0, 0, Math.exp(event.deltaY * 0.001));
    },
    { passive: false },
  );
  canvas.addEventListener('dblclick', () => choose(current));
  window.addEventListener('keydown', (event) => {
    if (event.altKey || event.metaKey || event.ctrlKey) return;
    switch (event.key) {
      case 'ArrowLeft':
        director.adjust(0.08, 0);
        break;
      case 'ArrowRight':
        director.adjust(-0.08, 0);
        break;
      case 'ArrowUp':
        director.adjust(0, 0.06);
        break;
      case 'ArrowDown':
        director.adjust(0, -0.06);
        break;
      case '+':
        director.adjust(0, 0, 0.9);
        break;
      case '-':
        director.adjust(0, 0, 1.1);
        break;
      case 'Home':
        choose(0);
        break;
      case 'Escape':
        nav.hidden = false;
        choose(current);
        break;
      case 'h':
        nav.hidden = !nav.hidden;
        break;
      default:
        if (!/^[1-5]$/.test(event.key)) return;
        choose(Number(event.key) - 1);
    }
    event.preventDefault();
  });

  function resize() {
    const { clientWidth: width, clientHeight: height } = canvas;
    if (!width || !height) return;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.5, Math.sqrt(2500000 / (width * height))));
    renderer.setSize(width, height, false);
    director.resize(width / height);
  }
  window.addEventListener('resize', resize);
  canvas.addEventListener('webglcontextlost', () => {
    notice.textContent = 'Restoring the public gallery…';
    notice.hidden = false;
  });
  canvas.addEventListener('webglcontextrestored', () => {
    refreshLighting();
    resize();
    notice.hidden = true;
  });
  resize();
  notice.hidden = true;
  nav.hidden = false;
}

try {
  open();
} catch (error) {
  notice.textContent = 'The gallery could not open. Check that WebGL 2 is available and reload.';
  console.error(error);
}
