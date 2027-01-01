import { openingSeconds, type DebatePlayer } from '../debate/player';

const scores = ['Royal', 'Formalities', 'Importance'] as const;
const chamberLevel = 0.36;
const speechLevel = 0.105;
const finaleLevel = 0.6;

// Use the whole speaking interval, including punctuation, to avoid pumping
// between words. The last fade follows the actual length of this sitting.
function mixLoop(gain: AudioParam, now: number, player: DebatePlayer, narrated: boolean) {
  const duckAt = openingSeconds - player.time - 0.5;
  const fadeAt = player.duration - player.time - 0.7;
  gain.setValueAtTime(0, now);
  gain.setTargetAtTime(narrated && duckAt <= 0 ? speechLevel : chamberLevel, now, 0.08);
  if (narrated && duckAt > 0) gain.setTargetAtTime(speechLevel, now + duckAt, 0.14);
  gain.setTargetAtTime(0, now + Math.max(0, fadeAt), 0.15);
}

async function load(context: AudioContext, name: string, signal: AbortSignal) {
  const response = await fetch('/assets/parliament/music/' + name + '.mp3', {
    mode: 'same-origin', credentials: 'omit', redirect: 'error', signal,
  });
  if (!response.ok) throw new Error('Missing chamber music');
  return context.decodeAudioData(await response.arrayBuffer());
}

// A separate mix keeps the score available for captioned sittings, even
// when the narration clock is discarded. Music never drives the camera.
export class ChamberMusic {
  private readonly output: GainNode;
  private request?: AbortController;
  private pair?: { score: string; loop: AudioBuffer; finale: AudioBuffer };
  private source?: AudioBufferSourceNode;
  private finaleStart?: number;
  private finaleElapsed = 0;
  private pending?: () => void;
  private failed = false;

  constructor(private readonly context: AudioContext, private readonly random = Math.random) {
    this.output = context.createGain();
    this.output.connect(context.destination);
  }

  get unavailable() {
    return this.failed;
  }

  set muted(value: boolean) {
    this.output.gain.value = value ? 0 : 1;
  }

  // Called from the admission or Replay gesture, never from a render tick.
  async select() {
    const score = scores[Math.floor(this.random() * scores.length)];
    // Drawing the same score is valid. Retain at most one decoded pair.
    const cached = this.pair?.score === score ? this.pair : undefined;
    this.stop();
    this.failed = false;
    const request = new AbortController();
    this.request = request;
    try {
      const [pair] = await Promise.all([cached ?? this.loadPair(score, request.signal), this.context.resume()]);
      if (request.signal.aborted) return;
      this.pair = pair;
      this.pending?.();
      this.pending = undefined;
    } catch {
      if (!request.signal.aborted) this.disable();
    }
  }

  private async loadPair(score: string, cancellation: AbortSignal) {
    const signal = AbortSignal.any([cancellation, AbortSignal.timeout(15000)]);
    const [loop, finale] = await Promise.all([
      load(this.context, score + '-Loop', signal),
      load(this.context, score + '-Finale', signal),
    ]);
    return { score, loop, finale };
  }

  private disable() {
    this.stop();
    this.failed = true;
  }

  private silence() {
    this.source?.stop();
    this.source?.disconnect();
    this.source = undefined;
    if (this.finaleStart !== undefined) {
      this.finaleElapsed += this.context.currentTime - this.finaleStart;
      this.finaleStart = undefined;
    }
  }

  stop() {
    this.request?.abort();
    this.pending = undefined;
    this.pair = undefined;
    this.silence();
    this.finaleElapsed = 0;
  }

  sync(player: DebatePlayer, suspended: boolean, narrated: boolean) {
    this.silence();
    this.pending = undefined;
    if (!player.ended) this.finaleElapsed = 0;
    if (this.failed || suspended || (player.paused && !player.ended)) return;
    if (!this.pair) {
      // A skipped intro can outrun decoding. Read the current playhead
      // when ready, unless a pause, seek or new viewing supersedes it.
      this.pending = () => this.sync(player, false, narrated);
      return;
    }

    const { loop, finale } = this.pair;
    if (player.ended && this.finaleElapsed >= finale.duration) return;
    try {
      const now = this.context.currentTime;
      const source = this.context.createBufferSource();
      source.buffer = player.ended ? finale : loop;
      source.loop = !player.ended;
      const volume = this.context.createGain();
      source.connect(volume);
      volume.connect(this.output);
      if (player.ended) {
        // The debate clock has stopped. Keep the coda on the audio clock
        // so a hidden tab can resume it without repeating the closing chord.
        volume.gain.value = finaleLevel;
        source.start(now, this.finaleElapsed);
        this.finaleStart = now;
      } else {
        mixLoop(volume.gain, now, player, narrated);
        source.start(now, player.time % loop.duration);
      }
      this.source = source;
    } catch {
      this.disable();
    }
  }
}

export function prepareMusic() {
  try {
    const music = new ChamberMusic(new AudioContext());
    void music.select();
    return music;
  } catch {
    return undefined;
  }
}
