import {
  ACESFilmicToneMapping,
  Mesh,
  SkinnedMesh,
  PCFShadowMap,
  PerspectiveCamera,
  WebGLRenderer,
} from 'three';
import { createChamber } from '../environment/chamber';
import { contactShadow } from '../environment/details';
import { deskHeight, stations } from '../stage';
import { performer } from './performer';
import { IndignationSounds } from '../audio/indignation';
import { memberAsset } from './memberAsset';
import { handContacts, memberIDs, portraitID, roster, type MemberID } from './roster';

const canvas = document.querySelector('canvas')!;
const selector = document.querySelector('select')!;
const notice = document.querySelector('p')!;
const button = (id: string) => document.querySelector<HTMLButtonElement>('#' + id)!;
type Actor = Awaited<ReturnType<typeof performer>>;

function release(actor: Actor) {
  actor.mixer.stopAllAction();
  actor.scene.removeFromParent();
  actor.scene.traverse((node) => {
    if (!(node instanceof Mesh)) return;
    node.geometry.dispose();
    node.material.dispose();
    if (node instanceof SkinnedMesh) node.skeleton.dispose();
  });
}

function portraits() {
  const effects = new IndignationSounds(memberIDs);
  const renderer = new WebGLRenderer({ canvas, antialias: true });
  renderer.toneMapping = ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.16;
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  const { scene, refreshLighting } = createChamber(renderer);
  // The high desk and the lower benches have different hand rests.
  const shadows = [-1, 1].map(() => contactShadow(0.4, 0.28));
  scene.add(...shadows);
  const camera = new PerspectiveCamera(21, 1, 0.05, 40);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  let actor: Actor | undefined;
  let pending: AbortController | undefined;
  let station = stations.motion;
  let last = 0;
  let timer: number | undefined;
  let lost = false;

  function draw() {
    clearTimeout(timer);
    if (!actor || document.hidden || lost) return;
    const now = performance.now();
    actor.rehearse((now - last) / 1000, effects);
    last = now;
    button('speak').disabled = button('react').disabled = actor.busy();
    renderer.render(scene, camera);
    if (actor.busy() || actor.listen.isRunning()) timer = window.setTimeout(draw, 1000 / 24);
  }
  function frame() {
    const { clientWidth: w, clientHeight: h } = canvas;
    if (!w || !h || lost) return;
    const close = button('zoom').getAttribute('aria-pressed') === 'true';
    const [x, y, z] = station.origin;
    const angle = station === stations.speaker ? 0 : 1.18;
    camera.position.set(x + 4 * Math.sin(angle), y + 1.64, z + 4 * Math.cos(angle));
    camera.lookAt(x, y + (close ? 1.69 : 1.46), z);
    camera.aspect = w / h;
    camera.fov = Math.max(
      close ? 11.2 : 21.6,
      (2 * Math.atan((close ? 0.095 : 0.18) / camera.aspect) * 180) / Math.PI,
    );
    camera.updateProjectionMatrix();
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.5, Math.sqrt(2500000 / (w * h))));
    renderer.setSize(w, h, false);
    draw();
  }
  function playback() {
    if (document.hidden) effects.stop();
    if (!actor) return;
    if (reduced.matches) actor.listen.stop();
    else actor.listen.play();
    last = performance.now();
    draw();
  }
  async function select(id: MemberID) {
    effects.stop();
    pending?.abort();
    const request = new AbortController();
    pending = request;
    const { signal } = request;
    const { name, desk } = roster[id];
    const hands = handContacts(id);
    selector.value = id;
    document.querySelector('#number')!.textContent =
      String(selector.selectedIndex + 1).padStart(2, '0') + ' / ' + memberIDs.length;
    notice.hidden = false;
    notice.textContent = 'Preparing the chamber…';
    canvas.style.visibility = 'hidden';
    button('speak').disabled = button('react').disabled = true;
    clearTimeout(timer);
    if (actor) release(actor);
    actor = undefined;
    try {
      const data = await memberAsset(id, signal);
      if (signal.aborted) return;
      station = desk === deskHeight.high ? stations.speaker : stations.motion;
      const next = await performer(data, station, id);
      // glTF parsing may complete after the visitor has moved to another seat.
      if (signal.aborted) return release(next);
      actor = next;
      scene.add(actor.scene);
      shadows.forEach((shadow, i) => {
        shadow.visible = i < hands.length;
        if (!shadow.visible) return;
        shadow.position.set(...hands[i]);
        next.scene.localToWorld(shadow.position);
      });
      canvas.setAttribute('aria-label', name);
      canvas.style.visibility = 'visible';
      notice.hidden = true;
      if (!reduced.matches) actor.listen.play();
      last = performance.now();
      frame();
    } catch (error) {
      if (signal.aborted) return;
      notice.hidden = false;
      notice.textContent = 'This portrait could not be displayed. Choose another member or reload.';
      console.error(error);
    }
  }

  function route() {
    void select(portraitID(location.hash));
  }
  for (const id of memberIDs) selector.add(new Option(roster[id].name, id));
  selector.onchange = () => {
    location.hash = selector.value;
  };
  for (const [id, step] of [
    ['previous', -1],
    ['next', 1],
  ] as const)
    button(id).onclick = () => {
      location.hash = memberIDs[(selector.selectedIndex + step + memberIDs.length) % memberIDs.length];
    };
  button('zoom').onclick = () => {
    const zoom = button('zoom');
    zoom.setAttribute('aria-pressed', String(zoom.getAttribute('aria-pressed') !== 'true'));
    frame();
  };
  for (const [id, gesture] of [
    ['speak', 'speaking'],
    ['react', 'indignation'],
  ] as const)
    button(id).onclick = () => {
      if (!actor) return;
      if (gesture === 'indignation') effects.enable();
      actor.play(gesture);
      last = performance.now();
      draw();
    };
  canvas.addEventListener('webglcontextlost', () => {
    effects.stop();
    lost = true;
    clearTimeout(timer);
  });
  canvas.addEventListener('webglcontextrestored', () => {
    lost = false;
    refreshLighting();
    last = performance.now();
    frame();
  });
  reduced.addEventListener('change', playback);
  document.addEventListener('visibilitychange', playback);
  window.addEventListener('hashchange', route);
  new ResizeObserver(frame).observe(canvas);
  route();
}

try {
  portraits();
} catch (error) {
  notice.textContent = 'The gallery could not open. Check that WebGL 2 is available and reload.';
  console.error(error);
}
