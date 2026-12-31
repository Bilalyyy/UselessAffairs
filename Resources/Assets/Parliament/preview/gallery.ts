import { ACESFilmicToneMapping, PCFShadowMap, WebGLRenderer, type Object3D, type Scene } from 'three';
import type { Office } from '../stage';
import { DebatePlayer, type Debate } from '../debate/player';
import { roster, desksFor, handContacts, resolveCast, seats, type Cast } from './roster';
import { contactShadow } from '../environment/details';
import { memberAsset } from './memberAsset';
import { openingAddress } from './opening';
import { broadcast } from './broadcast';
import { seatMembers, type SeatedMembers } from './cast';
import { CameraDirector } from '../direction/camera';
import { portraitRenderer } from './portrait';
import { installMinister } from './minister';
import { shots, cabinetView } from '../direction/views';
import { createChamber } from '../environment/chamber';

const canvas = document.querySelector('canvas')!;
const nav = document.querySelector('nav')!;
const notice = document.querySelector<HTMLElement>('#notice')!;

export interface Sitting extends Debate {
  readonly cast: Cast;
}

function arrangeMembers(scene: Scene, cast: SeatedMembers, exhibit?: () => Object3D) {
  for (const seat of seats) {
    const actor = cast[seat];
    for (const point of handContacts(actor.id)) {
      const shade = contactShadow(0.42, 0.31);
      shade.position.set(...point);
      actor.scene.add(shade);
    }
    scene.add(actor.scene);
  }
  if (exhibit) {
    const prop = exhibit();
    prop.position.set(-0.14, roster[cast.motion.id].desk + 0.005, 1.055);
    cast.motion.scene.add(prop);
  }
}

export async function openGallery(sitting: Sitting, exhibit?: () => Object3D) {
  const ids = resolveCast(sitting.cast);
  const player = new DebatePlayer(sitting);
  const cast = await seatMembers(ids, memberAsset);
  const renderer = new WebGLRenderer({ canvas, antialias: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = PCFShadowMap;
  renderer.toneMapping = ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.16;
  const { scene, refreshLighting } = createChamber(renderer, desksFor(ids));
  arrangeMembers(scene, cast, exhibit);
  function occupantAt(office?: Office) {
    return office && office !== 'minister' ? cast[office] : undefined;
  }
  const minister = await installMinister(scene);
  const { cabinet } = minister;
  const mechanism = document.querySelector<HTMLFieldSetElement>('#mechanism')!;
  const hatch = document.querySelector<HTMLButtonElement>('#hatch')!;
  const clash = document.querySelector<HTMLButtonElement>('#clash')!;
  const inspect = document.querySelector<HTMLButtonElement>('#inspect')!;
  let closeup = false;
  function linkedView() {
    return Math.max(
      0,
      shots.findIndex((shot) => shot.office && location.hash === '#' + shot.office),
    );
  }
  let current = linkedView();
  let member = occupantAt(shots[current].office);
  const render = portraitRenderer(renderer, scene);
  const director = new CameraDirector(shots[current], render);
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  const controls = document.querySelector<HTMLFieldSetElement>('#performance')!;
  const reaction = document.querySelector<HTMLButtonElement>('#react')!;
  const speech = document.querySelector<HTMLButtonElement>('#speak')!;
  const watch = document.querySelector<HTMLButtonElement>('#watch')!;
  const leave = document.querySelector<HTMLButtonElement>('#leave')!;
  const show = broadcast(player, cast, director, playback);
  const opening = openingAddress(minister, director, reducedMotion, () => {
    location.hash = 'debate';
  });
  const frameDelay = 1000 / 24;
  let timer: number | undefined;
  let last = 0;
  let lost = false;

  const atLectern = () => shots[current].office === 'minister' && !show.active;
  function scheduleFrame() {
    clash.disabled = !cabinet.ready;
    const busy = member?.busy() ?? false;
    controls.toggleAttribute('disabled', busy);
    const running = show.active
      ? show.running
      : member?.listen.isRunning() || busy || (atLectern() && cabinet.moving);
    if (!lost && !document.hidden && running) {
      timer = window.setTimeout(tick, frameDelay);
    }
  }
  // Explicit gestures remain available when automatic motion is disabled.
  function playback() {
    clearTimeout(timer);
    if (opening.active) {
      opening.suspend(lost || document.hidden);
      return;
    }
    controls.hidden = nav.hidden || !member;
    mechanism.hidden = nav.hidden || !atLectern();
    watch.hidden = nav.hidden;
    last = performance.now();
    // The gallery only ticks the mechanism while the Minister is in view.
    if (!atLectern()) cabinet.finish();
    if (show.active) {
      if (!lost && !document.hidden) show.draw(reducedMotion.matches);
      scheduleFrame();
      return;
    }
    if (atLectern()) {
      scheduleFrame();
      return;
    }
    if (!member) return;
    speech.setAttribute('aria-label', 'Test speech for ' + member.name);
    reaction.setAttribute('aria-label', 'Indignation of ' + member.name);
    if (reducedMotion.matches) member.listen.stop();
    else member.listen.play();
    scheduleFrame();
  }
  function tick() {
    const now = performance.now();
    const elapsed = (now - last) / 1000;
    last = now;
    if (show.active) show.advance(elapsed, reducedMotion.matches);
    else if (atLectern()) {
      cabinet.update(elapsed);
      if (!director.moving) render(director.camera);
    } else if (member) {
      member.mixer.update(elapsed);
      if (!director.moving) render(director.camera);
    }
    scheduleFrame();
  }
  hatch.onclick = () => {
    cabinet.toggle();
    if (reducedMotion.matches) cabinet.finish();
    hatch.textContent = cabinet.targetOpen ? 'Close hatch' : 'Open hatch';
    playback();
    if (reducedMotion.matches) render(director.camera);
  };
  clash.onclick = () => {
    cabinet.clash();
    playback();
  };
  inspect.onclick = () => {
    closeup = !closeup;
    inspect.setAttribute('aria-pressed', String(closeup));
    director.moveTo(closeup ? cabinetView : shots[current], !reducedMotion.matches, 'dolly');
  };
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
    if (show.active) show.stopActors();
    if (!opening.active && reducedMotion.matches) cabinet.finish();
    playback();
    if (!opening.active && !show.active) render(director.camera);
  });
  function choose(index: number) {
    const returningFromCabinet = closeup && current === index;
    if (current !== index) {
      member?.mixer.stopAllAction();
      const { office } = shots[index];
      member = occupantAt(office);
      // Keep the selected desk on reload or recast without filling browser history.
      const hash = '#' + (office ?? 'gallery');
      if (location.hash !== hash) history.replaceState(history.state, '', hash);
    }
    closeup = false;
    inspect.setAttribute('aria-pressed', 'false');
    current = index;
    buttons.forEach((button, i) => button.setAttribute('aria-pressed', String(i === index)));
    playback();
    director.moveTo(shots[index], !reducedMotion.matches, returningFromCabinet ? 'dolly' : 'arc');
  }
  const appointments: string[] = [];
  const buttons = shots.map((shot, i) => {
    const btn = document.createElement('button');
    btn.textContent = shot.name;
    const occupant = occupantAt(shot.office);
    if (occupant) {
      appointments.push(shot.name + ', ' + occupant.name);
      const name = document.createElement('small');
      name.textContent = occupant.name;
      btn.append(name);
    }
    btn.setAttribute('aria-pressed', String(i === current));
    btn.onclick = () => choose(i);
    nav.insertBefore(btn, nav.querySelector('a'));
    return btn;
  });

  const galleryDescription = appointments.join('. ') + '. ' + canvas.getAttribute('aria-label');
  canvas.setAttribute('aria-label', galleryDescription);
  function route() {
    opening.close();
    if (location.hash === '#debate') {
      nav.hidden = true;
      canvas.setAttribute('aria-label', 'Re-enactment in the debating chamber');
      show.open();
      resize();
      playback();
    } else {
      const returning = show.active;
      if (returning) show.close();
      canvas.setAttribute('aria-label', galleryDescription);
      nav.hidden = false;
      resize();
      choose(linkedView());
      if (returning) watch.focus({ preventScroll: true });
    }
  }
  watch.onclick = () => {
    clearTimeout(timer);
    member?.mixer.stopAllAction();
    cabinet.finish();
    nav.hidden = true;
    controls.hidden = true;
    mechanism.hidden = true;
    watch.hidden = true;
    canvas.setAttribute('aria-label', 'The Minister delivers the opening address');
    opening.open();
  };
  leave.onclick = () => {
    location.hash = shots[current].office ?? 'gallery';
  };
  window.addEventListener('hashchange', route);

  let drag: { id: number; x: number; y: number } | undefined;
  canvas.addEventListener('pointerdown', (event) => {
    if (opening.active || show.active || !event.isPrimary || event.button !== 0) return;
    canvas.setPointerCapture(event.pointerId);
    drag = { id: event.pointerId, x: event.clientX, y: event.clientY };
  });
  canvas.addEventListener('pointermove', (event) => {
    if (opening.active || show.active || !drag || event.pointerId !== drag.id) return;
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
      if (opening.active || show.active || event.ctrlKey) return;
      event.preventDefault();
      director.adjust(0, 0, Math.exp(event.deltaY * 0.001));
    },
    { passive: false },
  );
  canvas.addEventListener('dblclick', () => {
    if (!opening.active && !show.active) choose(current);
  });
  window.addEventListener('keydown', (event) => {
    if (event.altKey || event.metaKey || event.ctrlKey) return;
    if (opening.active) {
      if (event.key === 'Escape') {
        opening.close();
        canvas.setAttribute('aria-label', galleryDescription);
        nav.hidden = false;
        choose(current);
        watch.focus({ preventScroll: true });
      } else if (event.code === 'Space' && !(event.target instanceof HTMLButtonElement)) {
        event.preventDefault();
        if (!event.repeat) opening.toggle();
      }
      return;
    }
    if (show.active) {
      if (event.key === 'Escape') leave.click();
      else if (event.code === 'Space' && !(event.target instanceof HTMLButtonElement)) {
        event.preventDefault();
        if (!event.repeat) show.togglePlayback();
      }
      return;
    }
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
        mechanism.hidden = nav.hidden || !atLectern();
        watch.hidden = nav.hidden;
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
  // Captions can also change the space left for the chamber at high text zoom.
  new ResizeObserver(resize).observe(canvas);
  canvas.addEventListener('webglcontextlost', () => {
    lost = true;
    if (opening.active) opening.suspend(true);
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
  notice.hidden = true;
  if (location.hash === '#debate') route();
  else {
    resize();
    nav.hidden = false;
    playback();
  }
}
