import type { MemberID } from './roster';

// Browsers restrict fetch from file URLs. A local companion script delivers
// the same bytes on its own script element, without a shared global callback.
function offlineModel(id: MemberID, signal: AbortSignal): Promise<Uint8Array<ArrayBuffer>> {
  return new Promise((resolve, reject) => {
    const script: HTMLScriptElement & { model?: string } = document.createElement('script');
    script.src = 'portraits/' + id + '.js';
    script.onerror = () => {
      script.remove();
      reject(new Error('Missing offline portrait: ' + id));
    };
    script.onload = () => {
      script.remove();
      try {
        signal.throwIfAborted();
        if (!script.model) throw new Error('Empty offline portrait: ' + id);
        const bytes = atob(script.model);
        const data = new Uint8Array(bytes.length);
        for (let i = 0; i < bytes.length; i++) data[i] = bytes.charCodeAt(i);
        resolve(data);
      } catch (error) {
        reject(error);
      }
    };
    document.head.append(script);
  });
}

export async function memberAsset(id: MemberID, signal: AbortSignal) {
  if (location.protocol === 'file:') return offlineModel(id, signal);
  const response = await fetch(id + '.glb', { signal });
  if (!response.ok) throw new Error('Missing portrait: ' + id);
  return new Uint8Array(await response.arrayBuffer());
}
