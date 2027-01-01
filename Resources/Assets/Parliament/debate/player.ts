import { captions } from './captions';

// Keep the establishing shot on the replay clock so pausing and seeking
// also control the arrival of the question, without shortening reading time.
const chamberSeconds = 3;
export const openingSeconds = chamberSeconds + 5;
const maxSpeechSeconds = 90;
const order = [
  { floor: 'motion', listener: 'opposition' },
  { floor: 'opposition', listener: 'motion' },
  { floor: 'motion', listener: undefined },
  { floor: 'opposition', listener: 'speaker' },
  { floor: 'speaker', listener: undefined },
] as const;
export type Seat = (typeof order)[number]['floor'];
export interface Debate {
  readonly number: number;
  readonly question: string;
  readonly lines: readonly [string, string, string, string, string];
}

export interface Moment {
  caption: string;
  floor?: Seat;
  turn: number;
  seconds: number;
  progress: number;
  jaw?: number;
  reaction?: { seat: Seat; progress: number };
}

// All times are seconds on a local replay clock. Sampling by absolute time
// lets a seek, replay or delayed frame reconstruct the same performance.
export class DebatePlayer {
  private readonly turns;
  readonly duration: number;
  private position = 0;
  private stopped = false;

  constructor(readonly debate: Debate, recorded?: readonly number[]) {
    if (debate.lines.length !== order.length || debate.lines.some((line) => !line.trim())) {
      throw new Error('A sitting requires five complete speeches');
    }
    const lines = debate.lines.map((line) => line.trim().split(/\s+/));
    if (recorded && (recorded.length !== lines.length || recorded.some(n => !Number.isFinite(n) || n <= 0))) {
      throw new Error('Incomplete speech timings');
    }
    const durations = recorded ?? lines.map((words) => Math.max(6, Math.round(words.length / 3) + 1));
    const total = durations.reduce((a, b) => a + b, 0);
    const speeches = recorded ? total : Math.min(maxSpeechSeconds, total);
    this.duration = openingSeconds + speeches;

    // Only silent performances use the register's rounded reading times.
    const boundary = (elapsed: number) =>
      openingSeconds + (recorded ? elapsed : Math.round((elapsed * speeches) / total));
    let elapsed = 0;
    this.turns = lines.map((words, index) => {
      const start = boundary(elapsed);
      elapsed += durations[index];
      const duration = boundary(elapsed) - start;
      return { index, ...order[index], start, duration, pages: captions(words) };
    });
  }

  get time() {
    return this.position;
  }
  get paused() {
    return this.stopped;
  }
  get ended() {
    return this.position >= this.duration;
  }

  seek(seconds: number) {
    this.position = Math.max(0, Math.min(seconds, this.duration));
    if (this.ended) this.stopped = true;
  }

  restart() {
    this.position = 0;
    this.stopped = false;
  }

  toggle() {
    if (this.ended) this.restart();
    else this.stopped = !this.stopped;
  }

  advance(seconds: number) {
    if (!this.paused) this.seek(this.position + seconds);
  }

  get moment(): Moment {
    if (this.ended)
      return { caption: 'The sitting is adjourned.', turn: order.length + 1, seconds: 0, progress: 1 };
    const turn = this.turns.find((t) => this.position >= t.start && this.position < t.start + t.duration);
    if (!turn)
      return {
        caption: this.position < chamberSeconds ? '' : this.debate.question,
        turn: 0,
        seconds: openingSeconds,
        progress: this.position / openingSeconds,
      };
    const elapsed = this.position - turn.start;
    const progress = elapsed / turn.duration;
    const page = turn.pages.find((page) => progress < page.until) ?? turn.pages[turn.pages.length - 1];
    const moment: Moment = {
      caption: page.text,
      floor: turn.floor,
      turn: turn.index + 1,
      seconds: turn.duration,
      progress,
    };
    // Briefly cut to a listener while the floor and subtitles stay with the advocate.
    const listener = turn.listener;
    const reaction = (elapsed - turn.duration * 0.58) / 2.6;
    if (listener && turn.duration >= 10 && reaction >= 0 && reaction < 1) {
      moment.reaction = { seat: listener, progress: reaction };
    }
    return moment;
  }
}
