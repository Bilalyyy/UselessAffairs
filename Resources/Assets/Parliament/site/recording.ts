interface RecordingUpdate {
  number: number;
  pending: boolean;
  recording?: string;
  frames?: string;
  cost?: string;
  repairNotice?: string;
}

// One outstanding read per gallery. Hidden tabs resume on return. A local
// deadline also bounds retries if the public record becomes unreachable.
export function followRecording(day: number, signal: AbortSignal): Promise<RecordingUpdate | undefined> {
  return new Promise(resolve => {
    const interval = 15_000;
    let timer: number;
    let busy = false;
    let stopped = false;

    function finish(update?: RecordingUpdate) {
      stopped = true;
      clearTimeout(timer);
      clearTimeout(deadline);
      signal.removeEventListener('abort', cancel);
      document.removeEventListener('visibilitychange', visibility);
      resolve(update);
    }
    function cancel() { finish(); }
    function visibility() {
      clearTimeout(timer);
      if (!document.hidden && !busy) void check();
    }
    async function check() {
      if (document.hidden || stopped || busy) return;
      busy = true;
      try {
        const response = await fetch('/parliament/' + day + '/recording', {
          cache: 'no-store', credentials: 'omit', mode: 'same-origin', redirect: 'error',
          signal: AbortSignal.any([signal, AbortSignal.timeout(8000)]),
        });
        // A withdrawn replay cannot receive a public recording. Only retry
        // transient failures while the gallery is still open.
        if (response.status === 404 || response.status === 410) return finish();
        if (response.ok) {
          const update: RecordingUpdate = await response.json();
          if (!stopped && update.number === day && update.pending === false) return finish(update);
        }
      } catch {
        // A temporary failure must not prevent a captioned performance.
      } finally {
        busy = false;
        if (!stopped && !document.hidden) timer = window.setTimeout(check, interval);
      }
    }
    const deadline = window.setTimeout(cancel, 31 * 60_000);
    if (signal.aborted) return cancel();
    signal.addEventListener('abort', cancel);
    document.addEventListener('visibilitychange', visibility);
    timer = window.setTimeout(check, interval);
  });
}
