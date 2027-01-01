import { openingAt, openingDuration } from '../direction/opening';
import type { CameraDirector } from '../direction/camera';
import type { installMinister } from './minister';
import { OpeningClock } from './openingClock';
import soundtrack from './opening.mp3';

export function openingAddress(
  minister: Awaited<ReturnType<typeof installMinister>>,
  director: CameraDirector,
  reduced: MediaQueryList,
  proceed: () => void,
) {
  const panel = document.querySelector<HTMLElement>('#opening')!;
  const pause = panel.querySelector<HTMLButtonElement>('#pause-opening')!;
  const sound = panel.querySelector<HTMLButtonElement>('#sound')!;
  const subtitle = panel.querySelector<HTMLElement>('#subtitles')!;
  const shade = panel.querySelector<HTMLElement>('#curtain')!;
  const audio = new Audio(soundtrack);
  const clock = new OpeningClock(audio);
  let frame: number | undefined;
  let paused = false;
  let suspended = false;
  let still: number | undefined;

  function draw() {
    const cue = openingAt(clock.time, reduced.matches);
    // Reduced motion only needs one render per still. Captions below
    // keep following the audio, even while the image stays unchanged.
    if (!reduced.matches || still !== cue.cabinetTime) {
      minister.cabinet.present(cue.cabinetTime);
      minister.address(cue.pitch, cue.eyes, cue.voice);
      director.present(cue.shot, 1);
      still = reduced.matches ? cue.cabinetTime : undefined;
    }
    shade.style.opacity = String(1 - cue.opacity);
    if (sound.disabled !== clock.silent) {
      sound.disabled = clock.silent;
      updateSound();
    }
    const caption = cue.caption || (clock.silent || audio.muted ? cue.effect : '');
    if (subtitle.textContent !== caption) subtitle.textContent = caption;
  }

  function tick() {
    clock.advance(performance.now());
    draw();
    if (clock.time >= openingDuration) {
      end();
      return;
    }
    frame = requestAnimationFrame(tick);
  }

  function sync() {
    if (frame !== undefined) cancelAnimationFrame(frame);
    panel.classList.toggle('paused', paused);
    pause.textContent = paused ? 'Resume' : 'Pause';
    if (panel.hidden || suspended || paused) {
      clock.pause();
      return;
    }
    clock.play(performance.now());
    frame = requestAnimationFrame(tick);
  }

  function close() {
    if (panel.hidden) return;
    panel.hidden = true;
    sync();
    minister.cabinet.finish();
    minister.address(0, 1, 0);
  }

  function end() {
    // Keep the last frame on screen until the debate takes over.
    if (frame !== undefined) cancelAnimationFrame(frame);
    clock.pause();
    proceed();
  }

  function toggle() {
    paused = !paused;
    sync();
  }

  function updateSound() {
    sound.textContent = clock.silent ? 'No audio' : audio.muted ? 'Unmute' : 'Mute';
  }

  sound.onclick = () => {
    audio.muted = !audio.muted;
    updateSound();
    draw();
  };
  pause.onclick = toggle;
  panel.querySelector<HTMLButtonElement>('#skip')!.onclick = end;

  return {
    get muted() {
      return audio.muted;
    },
    get active() {
      return !panel.hidden;
    },
    open() {
      paused = suspended = false;
      still = undefined;
      clock.reset();
      updateSound();
      panel.hidden = false;
      pause.focus({ preventScroll: true });
      sync();
      draw();
    },
    suspend(value: boolean) {
      suspended = value;
      if (!suspended) draw();
      sync();
    },
    close,
    toggle,
  };
}
