import { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { broadcast } from '../preview/broadcast';
import { openingAddress } from '../preview/opening';
import playback from '../preview/playback.html';
import { prepareStage, type LoadAsset } from '../preview/stage';
import { readSitting } from './record';
import './player.css';

const admission = document.querySelector<HTMLElement>('#admission')!;
const status = admission.querySelector<HTMLElement>('[role=status]')!;
const enter = admission.querySelector<HTMLButtonElement>('#enter')!;
const record = admission.querySelector<HTMLAnchorElement>('a')!;

const load: LoadAsset = async (id, signal) => {
  const response = await fetch('/assets/parliament/3d/' + id + '.glb', {
    mode: 'same-origin',
    credentials: 'omit',
    redirect: 'error',
    signal: AbortSignal.any([signal, AbortSignal.timeout(60000)]),
  });
  if (!response.ok) throw new Error('Missing gallery model');
  return new Uint8Array(await response.arrayBuffer());
};

async function prepare() {
  status.textContent = 'The Clerk is arranging the seating.';
  const sitting = readSitting(admission);
  const canvas = document.createElement('canvas');
  canvas.setAttribute('aria-label', 'Parliamentary debate · Sitting No. ' + sitting.number);
  const context = canvas.getContext('webgl2', { antialias: true });
  if (!context) throw new Error('WebGL 2 unavailable');
  const { player, cast, minister, render, fit, refreshLighting } = await prepareStage(canvas, sitting, load);
  if (context.isContextLost()) throw new Error('WebGL 2 interrupted during setup');
  const main = document.querySelector('main')!;
  main.prepend(canvas);
  // Only the static, bundled controls go through the HTML parser.
  main.insertAdjacentHTML('beforeend', playback);
  const closing = main.querySelector<HTMLElement>('#adjournment');
  if (closing) main.querySelector('#broadcast .minutes')!.append(closing);
  const camera = new CameraDirector(shots[0], render);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const show = broadcast(player, cast, camera, refresh);
  const opening = openingAddress(minister, camera, reduced, () => {
    opening.close();
    show.open();
    fit(camera);
    refresh();
  });
  const leave = document.querySelector<HTMLButtonElement>('#leave')!;
  const panels = main.querySelectorAll<HTMLElement>('#opening, #broadcast');
  leave.title = 'Return to the written record';
  leave.setAttribute('aria-label', leave.title);
  leave.onclick = () => record.click();

  let timer: number | undefined;
  let last = 0;
  let lost = false;
  function tick() {
    const now = performance.now();
    show.advance((now - last) / 1000, reduced.matches);
    last = now;
    if (show.running) timer = window.setTimeout(tick, 1000 / 24);
  }
  function refresh() {
    clearTimeout(timer);
    const suspended = lost || document.hidden;
    if (opening.active) return opening.suspend(suspended);
    if (suspended || !show.active) return;
    last = performance.now();
    show.draw(reduced.matches);
    if (show.running) timer = window.setTimeout(tick, 1000 / 24);
  }
  function resize() {
    if (!lost) fit(camera);
  }
  document.addEventListener('visibilitychange', refresh);
  reduced.addEventListener('change', () => {
    show.stopActors();
    refresh();
  });
  window.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') leave.click();
    if (event.code !== 'Space' || event.target instanceof HTMLButtonElement || !admission.hidden) return;
    event.preventDefault();
    if (event.repeat) return;
    if (opening.active) opening.toggle();
    else show.togglePlayback();
  });
  // Keep a usable exit to the written record even if the GPU never comes back.
  function updateAdmission() {
    admission.hidden = !lost && (opening.active || show.active);
    status.hidden = !lost;
    enter.hidden = lost;
    panels.forEach((panel) => { panel.inert = lost; });
  }
  canvas.addEventListener('webglcontextlost', () => {
    lost = true;
    status.textContent = 'The sitting is paused while the Chamber is restored.';
    updateAdmission();
    refresh();
  });
  canvas.addEventListener('webglcontextrestored', () => {
    lost = false;
    refreshLighting();
    resize();
    updateAdmission();
    refresh();
  });
  new ResizeObserver(resize).observe(canvas);
  resize();
  enter.onclick = () => {
    admission.hidden = true;
    opening.open();
  };
  updateAdmission();
}

prepare().catch(() => {
  status.textContent = 'The Chamber could not be opened in 3D. The written record remains in force.';
});
