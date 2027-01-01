import { DebatePlayer } from '../debate/player';
import { prepareVoices } from './voices';
import { prepareAdmission } from './admission';
import { ChamberMusic } from './music';
import { IndignationSounds } from '../audio/indignation';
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
  const startedAt = performance.now();
  status.textContent = 'The Clerk is arranging the seating.';
  const sitting = readSitting(admission);
  const canvas = document.createElement('canvas');
  canvas.setAttribute('aria-label', 'Parliamentary debate · Sitting No. ' + sitting.number);
  const context = canvas.getContext('webgl2', { antialias: true });
  if (!context) throw new Error('WebGL 2 unavailable');
  const pending = admission.dataset.audioPending === 'true';
  const recording = prepareVoices(sitting.number, admission.dataset.recording, admission.dataset.frames, pending);
  const stage = await prepareStage(canvas, sitting, load).catch(error => {
    recording?.cancel();
    throw error;
  });
  const { cast, minister, render, fit, refreshLighting } = stage;
  if (context.isContextLost()) {
    recording?.cancel();
    throw new Error('WebGL 2 interrupted during setup');
  }
  const main = document.querySelector('main')!;
  main.prepend(canvas);
  // Only the static, bundled controls go through the HTML parser.
  main.insertAdjacentHTML('beforeend', playback);
  const closing = main.querySelector<HTMLElement>('#adjournment')!;
  const decision = closing.querySelector<HTMLAnchorElement>('.house-decision')!;
  main.querySelector('#broadcast .minutes')!.append(closing);
  const camera = new CameraDirector(shots[0], render);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const effects = new IndignationSounds(Object.values(cast).map(member => member.id));
  let music: ChamberMusic | undefined;
  let show: ReturnType<typeof broadcast> | undefined;
  const entry = prepareAdmission(admission, recording, startedAt);
  const replayStatus = document.querySelector<HTMLElement>('#replay-status')!;

  const opening = openingAddress(minister, camera, reduced, () => {
    opening.close();
    begin(opening.muted);
  });

  // Rebuild the clock only between viewings. Switching to a late narration
  // mid-speech would also move the subtitles, camera and remaining time.
  function begin(muted: boolean) {
    const voice = recording?.take();
    const player = voice ? new DebatePlayer(sitting, voice.lengths) : stage.player;
    if (voice) replayStatus.hidden = true;
    show = broadcast(player, cast, camera, refresh, {
      voice, music, effects, replay: voice || !recording ? undefined : replay,
    });
    show.open(muted);
    fit(camera);
    refresh();
  }

  function replay(muted: boolean) {
    show?.close();
    recording?.unlock();
    void music?.select();
    begin(muted);
  }
  const leave = document.querySelector<HTMLButtonElement>('#leave')!;
  const panels = main.querySelectorAll<HTMLElement>('#opening, #broadcast');
  leave.title = 'Close gallery and follow the case (Esc)';
  leave.setAttribute('aria-label', leave.title);
  leave.onclick = () => decision.click();

  let timer: number | undefined;
  let last = 0;
  let lost = false;
  function tick() {
    if (!show) return;
    const now = performance.now();
    show.advance((now - last) / 1000, reduced.matches);
    last = now;
    if (show.running) timer = window.setTimeout(tick, 1000 / 24);
  }
  function refresh() {
    clearTimeout(timer);
    const suspended = lost || document.hidden;
    if (opening.active) return opening.suspend(suspended);
    if (!show) return;
    show.syncAudio(suspended);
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
    show?.stopActors();
    refresh();
  });
  window.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') leave.click();
    if (event.code !== 'Space' || event.target instanceof HTMLButtonElement || !admission.hidden) return;
    event.preventDefault();
    if (event.repeat) return;
    if (opening.active) opening.toggle();
    else show?.togglePlayback();
  });
  // Keep a usable exit to the written record even if the GPU never comes back.
  function updateAdmission() {
    admission.hidden = !lost && (opening.active || !!show?.active);
    status.hidden = !lost;
    entry.suspend(lost);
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
    if (enter.hidden || admission.hidden) return;
    recording?.unlock();
    try {
      const audio = new AudioContext();
      effects.enable(audio);
      music = new ChamberMusic(audio);
      void music.select();
    } catch {
      // The independent narration and caption clocks remain available.
    }
    admission.hidden = true;
    opening.open();
  };
  if (recording) {
    replayStatus.hidden = false;
    replayStatus.textContent = 'The recording is pending.';
    void recording.settled.then(cost => {
      const amount = closing.querySelector('.house-cost dd');
      if (amount && cost) amount.textContent = cost;
      if (recording.take()) {
        replayStatus.textContent = 'The recording is ready. Select Replay to hear the House.';
      } else {
        replayStatus.hidden = true;
      }
    });
  }
  window.addEventListener('pagehide', () => show?.syncAudio(true));
  updateAdmission();
}

prepare().catch(() => {
  status.textContent = 'The Chamber could not be opened in 3D. The written record remains in force.';
});
