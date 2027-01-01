import type { prepareVoices } from './voices';

const maximumWait = 90_000;
const notices = [
  'The Clerk is taking attendance. The echo has answered twice.',
  'The Opposition objects to the tone of the silence.',
  'A sigh has been entered in the minutes at the request of its author.',
  'The Speaker has asked the microphones to declare any interests.',
  'The House is considering whether a pause may be interrupted.',
  'A cough has been withdrawn following a point of order.',
  'The Clerk is checking the spelling of a prolonged hesitation.',
  'The motion to dispense with further delay awaits a second reading.',
  'The Speaker has granted the silence one final opportunity to respond.',
  'The House has voted to hear the matter in alphabetical order.',
  'The Clerk is establishing which member said nothing first.',
  'The Opposition has requested a verbatim account of the nod.',
];

// The rendering clock and the recording deadline are independent. Opening
// the captioned fallback never cancels delivery for the next viewing.
export function prepareAdmission(
  root: HTMLElement,
  recording: ReturnType<typeof prepareVoices>,
  startedAt: number,
) {
  const enter = root.querySelector<HTMLButtonElement>('#enter')!;
  const status = root.querySelector<HTMLElement>('#voice-status')!;
  // Preserve the Clerk's notice for a queued repair. Replays never wait for archive work.
  const captionNotice = status.textContent?.trim() || 'The recording is unavailable. The House will proceed with captions.';
  const waiting = root.querySelector<HTMLElement>('#voice-wait')!;
  const notice = waiting.querySelector('p')!;
  let suspended = false;
  let state: 'waiting' | 'delayed' | 'captioned' | 'ready' = recording ? 'waiting' : 'captioned';
  let deadline: number | undefined;
  let rotation: number | undefined;

  function render() {
    const pending = state === 'waiting';
    enter.hidden = suspended || pending;
    enter.textContent = state === 'ready' ? 'Begin proceedings' : 'Begin captioned proceedings';
    status.hidden = suspended;
    waiting.hidden = suspended || !pending;
    status.textContent = {
      waiting: 'Awaiting the official recording',
      delayed: 'The recording is delayed. The House may now proceed with captions.',
      captioned: recording?.repairNotice || captionNotice,
      ready: 'The House is ready to be heard.',
    }[state];
  }

  function finish(result: 'delayed' | 'captioned' | 'ready') {
    window.clearTimeout(deadline);
    window.clearInterval(rotation);
    state = result;
    render();
  }

  if (recording) {
    const remaining = maximumWait - (performance.now() - startedAt);
    let index = 0;
    notice.textContent = notices[index];
    rotation = window.setInterval(() => {
      if (waiting.hidden || document.hidden) return;
      index = (index + 1) % notices.length;
      notice.textContent = notices[index];
    }, 8000);
    deadline = window.setTimeout(() => finish('delayed'), Math.max(0, remaining));
    void recording.settled.then(() => finish(recording.take() ? 'ready' : 'captioned'));
  }
  render();

  return {
    suspend(value: boolean) {
      suspended = value;
      render();
    },
  };
}
