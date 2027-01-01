import { openingSeconds } from '../debate/player';
import { followRecording } from './recording';

const rate = 24_000;

// The server measures each turn before encoding the complete sitting. Allow
// one small decoder padding discrepancy, never a missing or truncated turn.
export function durations(header: string, seconds: number) {
  const frames = header.split(',').map(Number);
  const total = frames.reduce((sum, count) => sum + count, 0);
  if (frames.length !== 5 || frames.some(n => !Number.isSafeInteger(n) || n <= 0 || n > 60 * rate)
      || total > 210 * rate || !Number.isFinite(seconds) || Math.abs(total / rate - seconds) > 0.12) {
    throw new Error('Invalid recording');
  }
  return frames.map(n => n / rate);
}

// Sample the speech at the same absolute time as the camera. Local energy
// closes the jaw at punctuation and between turns, including after seeking.
export function articulation(samples: Float32Array, sampleRate: number, time: number) {
  const start = Math.max(0, Math.floor((time - 0.025) * sampleRate));
  const end = Math.min(samples.length, Math.ceil((time + 0.035) * sampleRate));
  if (end <= start) return 0;
  let energy = 0;
  for (let i = start; i < end; i++) energy += samples[i] ** 2;
  return Math.min(1, Math.max(0, (Math.sqrt(energy / (end - start)) - 0.006) * 7));
}

export class Voices {
  private source?: AudioBufferSourceNode;
  private readonly volume: GainNode;
  private origin = 0;
  private failed = false;
  private lastTime = 0;
  private lastProgress = 0;

  constructor(
    private readonly context: AudioContext,
    private readonly audio: AudioBuffer,
    readonly lengths: number[],
  ) {
    this.volume = context.createGain();
    this.volume.connect(context.destination);
  }

  set muted(value: boolean) {
    this.volume.gain.value = value ? 0 : 1;
  }

  get unavailable() {
    return this.failed;
  }

  stop() {
    this.source?.stop();
    this.source?.disconnect();
    this.source = undefined;
  }

  private disable() {
    this.stop();
    this.failed = true;
  }

  sync(time: number, running: boolean) {
    this.stop();
    if (!running || this.failed) return;
    if (this.context.state !== 'running') return this.disable();
    try {
      const source = this.context.createBufferSource();
      source.buffer = this.audio;
      const now = this.context.currentTime;
      this.origin = now - time;
      this.lastTime = now;
      this.lastProgress = performance.now();
      // stop() is illegal until start() has succeeded. A blocked device
      // must leave the caption clock usable and no half-started source.
      source.start(now + Math.max(0, openingSeconds - time), Math.max(0, time - openingSeconds));
      this.source = source;
      source.connect(this.volume);
    } catch {
      this.disable();
    }
  }

  get time() {
    if (!this.source) return undefined;
    if (this.context.state !== 'running') {
      this.disable();
      return undefined;
    }
    const now = this.context.currentTime;
    if (now !== this.lastTime) {
      this.lastTime = now;
      this.lastProgress = performance.now();
    } else if (performance.now() - this.lastProgress > 2000) {
      this.disable();
      return undefined;
    }
    return now - this.origin;
  }

  jaw(time: number) {
    if (this.failed) return undefined;
    return articulation(this.audio.getChannelData(0), this.audio.sampleRate, time - openingSeconds);
  }
}

function recordingIntegrity(day: number, url: string) {
  const match = /^https:\/\/[a-z0-9][a-z0-9-]{1,61}[a-z0-9]\.t3\.tigrisfiles\.io\/parliament\/([0-9]+)\/([0-9a-f]{64})\.mp3$/.exec(url);
  if (!match || match[1] !== String(day)) return;
  // The object key is the digest of the uploaded MP3. Let fetch verify it
  // before the browser hands any bytes to the decoder.
  const bytes = match[2].match(/../g)!.map(pair => parseInt(pair, 16));
  return 'sha256-' + btoa(String.fromCharCode(...bytes));
}

// A delayed track can still arrive after captioned admission. Commit to one
// clock when the curtain falls and keep the recording for the next viewing.
export function prepareVoices(day: number, url?: string, frames?: string, pending = false) {
  if (!pending && (!url || !frames || !recordingIntegrity(day, url))) return;
  let context: AudioContext;
  try {
    context = new AudioContext({ sampleRate: rate });
  } catch {
    return;
  }

  const request = new AbortController();
  let ready: Voices | undefined;
  let repairNotice: string | undefined;
  function cancel() {
    if (request.signal.aborted) return;
    request.abort();
    ready = undefined;
    void context.close().catch(() => {});
  }

  async function load(source: string, timing: string) {
    const integrity = recordingIntegrity(day, source);
    if (!integrity) return;
    const response = await fetch(source, {
      integrity, mode: 'cors', credentials: 'omit', redirect: 'error', referrerPolicy: 'no-referrer',
      signal: AbortSignal.any([request.signal, AbortSignal.timeout(8000)]),
    });
    if (!response.ok || !response.headers.get('content-type')?.startsWith('audio/mpeg')
        || Number(response.headers.get('content-length')) > 4_000_000) return;
    const data = await response.arrayBuffer();
    if (data.byteLength === 0 || data.byteLength > 4_000_000) return;
    const audio = await context.decodeAudioData(data);
    if (!request.signal.aborted) ready = new Voices(context, audio, durations(timing, audio.duration));
  }

  async function settle() {
    const update = pending ? await followRecording(day, request.signal) : undefined;
    if (typeof update?.repairNotice === 'string') repairNotice = update.repairNotice;
    const source = update?.recording ?? url;
    const timing = update?.frames ?? frames;
    if (!request.signal.aborted && typeof source === 'string' && typeof timing === 'string') {
      await load(source, timing).catch(cancel);
    }
    if (!ready) cancel();
    // A failed download does not invalidate a charge already posted by the Treasury.
    return typeof update?.cost === 'string' ? update.cost : undefined;
  }
  const settled = settle();
  return {
    settled,
    get repairNotice() { return repairNotice; },
    unlock() {
      if (!request.signal.aborted) void context.resume().catch(cancel);
    },
    take() {
      return ready;
    },
    cancel,
  };
}
