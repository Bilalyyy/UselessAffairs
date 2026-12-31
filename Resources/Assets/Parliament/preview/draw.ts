import { memberIDs, roster, seats, type Cast } from './roster';

// Only the local rehearsal can change a cast. A link keeps the draw across
// reloads, camera changes and replays, including when opened from disk.
export function drawLink(url: URL, random = Math.random) {
  const next = new URL(url);
  const pool = [...memberIDs];
  for (const seat of seats) {
    const [id] = pool.splice(Math.floor(random() * pool.length), 1);
    next.searchParams.set(seat, id);
  }
  return next;
}

export function rehearsalCast(params: URLSearchParams, original: Cast): Cast {
  if (!seats.some((seat) => params.has(seat))) return original;
  function name(seat: keyof Cast) {
    const values = params.getAll(seat);
    const id = memberIDs.find((key) => key === values[0]);
    if (values.length !== 1 || !id) throw new Error('Invalid rehearsal link');
    return roster[id].name;
  }
  return { motion: name('motion'), opposition: name('opposition'), speaker: name('speaker') };
}
