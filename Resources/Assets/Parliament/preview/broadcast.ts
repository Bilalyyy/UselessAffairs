import type { DebatePlayer } from '../debate/player';
import type { CameraDirector } from '../direction/camera';
import { shots } from '../direction/views';
import { seats } from './roster';
import type { SeatedMembers } from './cast';
import type { IndignationSounds } from '../audio/indignation';

function timestamp(seconds: number) {
  return Math.floor(seconds / 60) + ':' + String(Math.floor(seconds % 60)).padStart(2, '0');
}

function setText(element: HTMLElement, value: string) {
  if (element.textContent !== value) element.textContent = value;
}

interface BroadcastAudio {
  voice?: {
    readonly time?: number;
    readonly unavailable: boolean;
    muted: boolean;
    jaw(time: number): number | undefined;
    sync(time: number, running: boolean): void;
    stop(): void;
  };
  music?: {
    readonly unavailable: boolean;
    muted: boolean;
    select(): Promise<void>;
    sync(player: DebatePlayer, suspended: boolean, narrated: boolean): void;
    stop(): void;
  };
  replay?: (muted: boolean) => void;
  effects?: Pick<IndignationSounds, 'muted' | 'unavailable' | 'advance' | 'stop'>;
}

export function broadcast(
  player: DebatePlayer,
  cast: SeatedMembers,
  camera: CameraDirector,
  refresh: () => void,
  { voice, music, effects, replay }: BroadcastAudio = {},
) {
  const panel = document.querySelector<HTMLElement>('#broadcast')!;
  const heading = panel.querySelector<HTMLElement>('#floor')!;
  const caption = panel.querySelector<HTMLElement>('#caption')!;
  const closing = panel.querySelector<HTMLElement>('#adjournment');
  const clock = panel.querySelector<HTMLElement>('#clock')!;
  const seek = panel.querySelector<HTMLInputElement>('input')!;
  const toggle = panel.querySelector<HTMLButtonElement>('#toggle')!;
  const mute = panel.querySelector<HTMLButtonElement>('#mute-voices')!;
  let muted = false;
  function setMute(value: boolean) {
    muted = value;
    if (voice) voice.muted = value;
    if (music) music.muted = value;
    if (effects) effects.muted = value;
    mute.textContent = value ? 'Unmute' : 'Mute';
    mute.onclick = () => setMute(!value);
  }
  const portraits = new Map(shots.map((shot) => [shot.office, shot]));
  panel.querySelector('#sitting')!.textContent = 'Sitting No. ' + player.debate.number;
  seek.max = String(player.duration);
  panel.querySelector('#duration')!.textContent = timestamp(player.duration);
  let previousShot: number | undefined;
  let previousTime: number | undefined;
  function stopActors() {
    effects?.stop();
    for (const actor of Object.values(cast)) actor.mixer.stopAllAction();
    previousShot = undefined;
  }

  function draw(reduced: boolean, advancing = false) {
    const moment = player.moment;
    if (voice) moment.jaw = voice.jaw(player.time);
    const silent = (!voice || voice.unavailable) && (!music || music.unavailable) && (!effects || effects.unavailable);
    if (mute.hidden !== silent) mute.hidden = silent;
    const floor = moment.floor;
    const subject = reduced ? floor : (moment.reaction?.seat ?? floor);
    const shot = portraits.get(subject)!;
    if (!reduced) {
      // Seeking reconstructs the pose silently. Only normal playback
      // crosses sound markers, in the listener's own clip time.
      for (const seat of seats) {
        const actor = cast[seat];
        const from = actor.indignationTime();
        actor.animation.pose(seat, moment, player.time);
        if (!advancing || !effects) continue;
        const to = actor.indignationTime();
        // The mixer resets at the cut. A frame can cross both the final
        // impact (the ruler, for example) and the end of the gesture.
        if (to > from) effects.advance(actor.id, from, to);
        else if (from > 0 && to === 0) effects.advance(actor.id, from, actor.indignationDuration);
      }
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
    const value = player.ended ? player.duration : Math.floor(player.time * 10) / 10;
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
    effects?.stop();
    if (player.ended && replay) return replay(muted);
    if (player.ended) void music?.select();
    player.toggle();
    refresh();
  }
  toggle.onclick = togglePlayback;
  seek.oninput = () => {
    effects?.stop();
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
    open(muted = false) {
      setMute(muted);
      stopActors();
      player.restart();
      panel.hidden = false;
      toggle.focus({ preventScroll: true });
    },
    syncAudio(suspended: boolean) {
      if (suspended || player.paused || panel.hidden) effects?.stop();
      voice?.sync(player.time, !suspended && !player.paused && !panel.hidden);
      music?.sync(player, suspended || panel.hidden, !!voice && !voice.unavailable);
    },
    close() {
      voice?.stop();
      music?.stop();
      stopActors();
      panel.hidden = true;
    },
    stopActors,
    togglePlayback,
    draw,
    advance(seconds: number, reduced: boolean) {
      const previous = player.time;
      const narrated = voice && !voice.unavailable;
      const position = voice?.time;
      if (position !== undefined && !player.paused) player.seek(position);
      else player.advance(seconds);
      if (player.ended) {
        voice?.stop();
        effects?.stop();
      }
      // Reading the narration clock can detect a stalled device. Restore
      // the captioned mix once, at the point the local clock takes over.
      if (player.ended || (narrated && voice.unavailable)) {
        music?.sync(player, panel.hidden, false);
      }
      // Avoid playing stale impacts after a long stall or a narration clock jump.
      const elapsed = player.time - previous;
      draw(reduced, !player.paused && elapsed > 0 && elapsed <= 0.25);
    },
  };
}
