import { openingDuration } from '../direction/opening';

const stallTimeoutMs = 2000;

// Follow the recording while it is available. If playback fails, keep
// advancing from the last rendered cue without counting time spent paused.
export class OpeningClock {
  private request = 0;
  private previous = 0;
  private lastProgress = 0;
  private position = 0;
  private fallback = false;

  constructor(private readonly audio: HTMLAudioElement) {}

  get time() {
    return this.position;
  }

  get silent() {
    return this.fallback;
  }

  reset() {
    this.pause();
    this.position = this.audio.currentTime = 0;
    this.fallback = false;
  }

  pause() {
    this.request++;
    this.audio.pause();
  }

  play(now: number) {
    this.previous = this.lastProgress = now;
    // A tab may go into the background between the final sample and
    // the next frame. Calling play() on an ended track would rewind it.
    if (this.fallback || this.audio.ended) return;
    const id = ++this.request;
    this.audio.play().catch(() => {
      // An intervening pause can reject an otherwise valid play request.
      if (this.request === id) this.fallback = true;
    });
  }

  advance(now: number) {
    if (this.audio.error) this.fallback = true;
    if (this.fallback) {
      this.position += (now - this.previous) / 1000;
    } else if (this.audio.ended) {
      this.position = openingDuration;
    } else if (this.audio.currentTime > this.position) {
      this.position = this.audio.currentTime;
      this.lastProgress = now;
    } else if (now - this.lastProgress >= stallTimeoutMs) {
      // A stalled network stream may neither reject play() nor emit an error.
      // Stop it before going silent so a late response cannot overlap the debate.
      this.pause();
      this.fallback = true;
    }
    this.previous = now;
  }
}
