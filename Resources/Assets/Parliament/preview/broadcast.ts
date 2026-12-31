import type { DebatePlayer } from '../debate/player';
import type { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { seats } from './roster';
import type { SeatedMembers } from './cast';

function timestamp(seconds: number) {
  return Math.floor(seconds / 60) + ':' + String(Math.floor(seconds % 60)).padStart(2, '0');
}

function setText(element: HTMLElement, value: string) {
  if (element.textContent !== value) element.textContent = value;
}

export function broadcast(
  player: DebatePlayer,
  cast: SeatedMembers,
  camera: CameraDirector,
  refresh: () => void,
) {
  const panel = document.querySelector<HTMLElement>('#broadcast')!;
  const heading = panel.querySelector<HTMLElement>('#floor')!;
  const caption = panel.querySelector<HTMLElement>('#caption')!;
  const closing = panel.querySelector<HTMLElement>('#adjournment');
  const clock = panel.querySelector<HTMLElement>('#clock')!;
  const seek = panel.querySelector<HTMLInputElement>('input')!;
  const toggle = panel.querySelector<HTMLButtonElement>('#toggle')!;
  const portraits = new Map(shots.map((shot) => [shot.office, shot]));
  panel.querySelector('#sitting')!.textContent = 'Sitting No. ' + player.debate.number;
  seek.max = String(player.duration);
  panel.querySelector('#duration')!.textContent = timestamp(player.duration);
  let previousShot: number | undefined;
  let previousTime: number | undefined;
  function stopActors() {
    for (const actor of Object.values(cast)) actor.mixer.stopAllAction();
    previousShot = undefined;
  }

  function draw(reduced: boolean) {
    const moment = player.moment;
    const floor = moment.floor;
    const subject = reduced ? floor : (moment.reaction?.seat ?? floor);
    const shot = portraits.get(subject)!;
    if (!reduced) {
      for (const seat of seats) cast[seat].animation.pose(seat, moment, player.time);
    }
    if (!reduced || previousShot !== moment.turn) {
      const push = reduced || moment.reaction ? 0 : (0.06 * (1 - Math.cos(Math.PI * moment.progress))) / 2;
      camera.present(shot, 1.02 - push);
    }
    previousShot = moment.turn;

    const label = floor
      ? cast[floor].name + '  ·  ' + portraits.get(floor)!.name
      : player.ended
        ? 'Record of proceedings'
        : 'Question before the House';
    setText(heading, moment.caption ? label : '');
    setText(caption, moment.caption);
    if (closing && closing.hidden === player.ended) closing.hidden = !player.ended;
    setText(toggle, player.ended ? 'Replay' : player.paused ? 'Play' : 'Pause');
    // The thumb, elapsed label and accessible value must cross each
    // second together, including the very last tick before adjournment.
    const value = Math.floor(player.time * 10) / 10;
    if (previousTime === value) return;
    previousTime = value;
    seek.valueAsNumber = value;
    seek.style.setProperty('--elapsed', (value / player.duration) * 100 + '%');
    const elapsed = timestamp(value);
    if (clock.textContent !== elapsed) {
      clock.textContent = elapsed;
      seek.setAttribute('aria-valuetext', elapsed + ' of ' + timestamp(player.duration));
    }
  }

  function togglePlayback() {
    player.toggle();
    refresh();
  }
  toggle.onclick = togglePlayback;
  seek.oninput = () => {
    player.seek(seek.valueAsNumber);
    refresh();
  };

  return {
    get active() {
      return !panel.hidden;
    },
    get running() {
      return !player.paused;
    },
    open() {
      stopActors();
      player.restart();
      panel.hidden = false;
      toggle.focus({ preventScroll: true });
    },
    close() {
      stopActors();
      panel.hidden = true;
    },
    stopActors,
    togglePlayback,
    draw,
    advance(seconds: number, reduced: boolean) {
      player.advance(seconds);
      draw(reduced);
    },
  };
}
