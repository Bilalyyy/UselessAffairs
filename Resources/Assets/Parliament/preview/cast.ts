import type { Seat } from '../debate/player';
import { stations } from '../stage';
import { roster, type Assignments, type MemberID } from './roster';
import { performer } from './performer';

type LoadModel = (id: MemberID, signal: AbortSignal) => Promise<Uint8Array<ArrayBuffer>>;
export type SeatedMembers = Awaited<ReturnType<typeof seatMembers>>;

// Resolve all three actors before handing any of them to the scene. The order
// in which the files arrive must never decide who receives the floor.
export async function seatMembers(ids: Assignments, load: LoadModel) {
  const request = new AbortController();
  async function actor(office: Seat) {
    const id = ids[office];
    const data = await load(id, request.signal);
    const member = await performer(data, stations[office], roster[id].name);
    return { id, ...member };
  }
  try {
    const [motion, opposition, speaker] = await Promise.all([
      actor('motion'),
      actor('opposition'),
      actor('speaker'),
    ]);
    return { motion, opposition, speaker };
  } catch (error) {
    request.abort();
    throw error;
  }
}
