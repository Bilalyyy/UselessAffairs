import type { MemberID } from '../preview/roster';
import throat from './throat.mp3';
import protractor from './protractor.mp3';
import pencil from './pencil.mp3';
import ruler from './ruler.mp3';
import magnifier from './magnifier.mp3';
import receipt from './receipt.mp3';
import spoon from './spoon.mp3';
import stamp from './stamp.mp3';
import breath from './breath.mp3';
import shears from './shears.mp3';

// Seconds in the member's Indignation clip, allowing for the attack of
// each recording. The same markers work at rehearsal and broadcast speed.
export const cues = {
  'sir-reginald-whitmore': { url: throat, at: [0.5], gain: 0.13 },
  'margaret-holloway': { url: protractor, at: [0.12], gain: 0.29 },
  'eleanor-pritchard': { url: pencil, at: [0.71, 1.15], gain: 0.24 },
  'arthur-pennington': { url: ruler, at: [2.07], gain: 0.24 },
  'edmund-blackwell': { url: magnifier, at: [2.6], gain: 0.19 },
  'beatrice-ashford': { url: receipt, at: [0.12], gain: 0.32 },
  'winston-fairchild': { url: spoon, at: [0.91], gain: 0.24 },
  'victoria-langley': { url: stamp, at: [0.85], gain: 0.2 },
  'harold-finch': { url: breath, at: [0.21], gain: 0.12 },
  'florence-beckett': { url: shears, at: [0.62], gain: 0.28 },
} as const satisfies Record<MemberID, { url: string; at: readonly number[]; gain: number }>;

export class IndignationSounds {
  private context?: AudioContext;
  private output?: GainNode;
  private readonly clips = new Map<MemberID, AudioBuffer>();
  private source?: AudioBufferSourceNode;
  private silent = false;

  constructor(private readonly members: readonly MemberID[]) {}

  // The public gallery shares the music context. The standalone rehearsal
  // can also unlock effects on the first explicit gesture.
  enable(shared?: AudioContext) {
    try {
      if (!this.context) {
        const context = shared ?? new AudioContext();
        this.output = context.createGain();
        this.output.connect(context.destination);
        this.context = context;
        for (const id of this.members) void this.load(context, id);
      }
      if (this.context.state !== 'running') void this.context.resume().catch(() => {});
    } catch {
      // A browser without Web Audio can still present every gesture.
    }
  }

  private async load(context: AudioContext, id: MemberID) {
    try {
      const response = await fetch(cues[id].url, {
        credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(8000),
      });
      if (!response.ok) return;
      this.clips.set(id, await context.decodeAudioData(await response.arrayBuffer()));
    } catch {
      // Missing effects are local to this member. Never play a missed cue late.
    }
  }

  get unavailable() {
    return this.clips.size === 0;
  }

  set muted(value: boolean) {
    this.silent = value;
    if (value) this.stop();
  }

  stop() {
    this.source?.stop();
    this.source?.disconnect();
    this.source = undefined;
  }

  advance(id: MemberID, from: number, to: number) {
    const context = this.context;
    const buffer = this.clips.get(id);
    if (!buffer || !this.output || this.silent || context?.state !== 'running') return;
    const cue = cues[id];
    // Only forward frames cross a marker. A slow frame covering both pencil
    // taps gets one tap, never two sounds stacked at the same instant.
    if (!cue.at.some(time => from < time && time <= to)) return;
    this.stop();
    try {
      const source = context.createBufferSource();
      this.output.gain.value = cue.gain;
      source.buffer = buffer;
      source.connect(this.output);
      source.start();
      this.source = source;
    } catch {
      this.clips.delete(id);
    }
  }
}
