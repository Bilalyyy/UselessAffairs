import { ACESFilmicToneMapping, PCFShadowMap, WebGLRenderer } from 'three';
import { seatMembers } from './cast';
import { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { createChamber } from '../environment/chamber';

const canvas = document.querySelector('canvas')!;
const nav = document.querySelector('nav')!;
const notice = document.querySelector<HTMLElement>('#notice')!;

async function open() {
  const renderer = new WebGLRenderer({ canvas, antialias: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  renderer.toneMapping = ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.16;
  const { scene, refreshLighting } = createChamber(renderer);
  const cast = await seatMembers(scene);
  function linkedView() {
    return Math.max(
      0,
      shots.findIndex((shot) => shot.office && location.hash === '#' + shot.office),
    );
  }
  let current = linkedView();
  let member = cast.get(shots[current].office);
  const director = new CameraDirector(shots[current], (camera) => renderer.render(scene, camera));
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  const controls = document.querySelector<HTMLFieldSetElement>('#performance')!;
  const reaction = document.querySelector<HTMLButtonElement>('#react')!;
  const speech = document.querySelector<HTMLButtonElement>('#speak')!;
  const frameDelay = 1000 / 24;
  let timer: number | undefined;
  let last = 0;
  let lost = false;

  function scheduleFrame() {
    if (!member) return;
    const busy = member.busy();
    controls.toggleAttribute('disabled', busy);
    if (!lost && !document.hidden && (member.listen.isRunning() || busy)) {
      timer = window.setTimeout(tick, frameDelay);
    }
  }
  // Explicit gestures remain available when automatic motion is disabled.
  function playback() {
    clearTimeout(timer);
    controls.hidden = nav.hidden || !member;
    if (!member) return;
    speech.setAttribute('aria-label', 'Test speech for ' + member.name);
    reaction.setAttribute('aria-label', 'Indignation of ' + member.name);
    if (reducedMotion.matches) member.listen.stop();
    else member.listen.play();
    last = performance.now();
    scheduleFrame();
  }
  function tick() {
    if (!member) return;
    const now = performance.now();
    member.mixer.update((now - last) / 1000);
    last = now;
    if (!director.moving) renderer.render(scene, director.camera);
    scheduleFrame();
  }
  speech.onclick = () => {
    member?.play('speaking');
    playback();
  };
  reaction.onclick = () => {
    member?.play('indignation');
    playback();
  };
  document.addEventListener('visibilitychange', playback);
  reducedMotion.addEventListener('change', () => {
    playback();
    renderer.render(scene, director.camera);
  });
  function choose(index: number) {
    if (current !== index) {
      member?.mixer.stopAllAction();
      member = cast.get(shots[index].office);
    }
    current = index;
    buttons.forEach((button, i) => button.setAttribute('aria-pressed', String(i === index)));
    playback();
    director.moveTo(shots[index], !reducedMotion.matches);
  }
  const buttons = shots.map((shot, i) => {
    const btn = document.createElement('button');
    btn.textContent = shot.name;
    btn.setAttribute('aria-pressed', String(i === current));
    btn.onclick = () => choose(i);
    nav.append(btn);
    return btn;
  });

  window.addEventListener('hashchange', () => choose(linkedView()));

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
        controls.hidden = nav.hidden || !member;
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
    lost = true;
    clearTimeout(timer);
    notice.textContent = 'Restoring the public gallery…';
    notice.hidden = false;
  });
  canvas.addEventListener('webglcontextrestored', () => {
    lost = false;
    refreshLighting();
    playback();
    resize();
    notice.hidden = true;
  });
  resize();
  notice.hidden = true;
  nav.hidden = false;
  playback();
}

open().catch((error) => {
  notice.textContent = 'The gallery could not open. Check that WebGL 2 is available and reload.';
  console.error(error);
});
