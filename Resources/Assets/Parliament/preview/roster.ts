import { deskHeight, type DeskHeights, type Point } from '../stage';
import type { Seat } from '../debate/player';

// Hand contacts and working height travel with the member, not the office.
export const roster = {
  'sir-reginald-whitmore': { name: 'Sir Reginald Whitmore', desk: deskHeight.high, hands: [-0.28, 0.28] },
  'margaret-holloway': { name: 'Margaret Holloway', desk: deskHeight.low, hands: [0.21] },
  'eleanor-pritchard': { name: 'Eleanor Pritchard', desk: deskHeight.low, hands: [0.14, -0.17] },
  'arthur-pennington': { name: 'Arthur Pennington', desk: deskHeight.low, hands: [0.21] },
  'edmund-blackwell': { name: 'Edmund Blackwell', desk: deskHeight.low, hands: [0.21] },
  'beatrice-ashford': { name: 'Beatrice Ashford', desk: deskHeight.low, hands: [0.21] },
  'winston-fairchild': { name: 'Winston Fairchild', desk: deskHeight.low, hands: [0.21] },
  'victoria-langley': { name: 'Victoria Langley', desk: deskHeight.low, hands: [0.21, -0.23] },
  'harold-finch': { name: 'Harold Finch', desk: deskHeight.low, hands: [0.21] },
  'florence-beckett': { name: 'Florence Beckett', desk: deskHeight.low, hands: [0.21] },
} as const;

export type MemberID = keyof typeof roster;
export const memberIDs = Object.keys(roster) as MemberID[];

export function portraitID(hash: string): MemberID {
  const value = hash.slice(1);
  return memberIDs.find((id) => id === value) ?? 'arthur-pennington';
}

export const seats = ['motion', 'opposition', 'speaker'] as const;
export type Cast = Readonly<Record<Seat, string>>;
export type Assignments = Readonly<Record<Seat, MemberID>>;

export function resolveCast(cast: Cast): Assignments {
  function identify(seat: Seat) {
    const id = memberIDs.find((key) => roster[key].name === cast?.[seat]);
    if (!id) throw new Error('Unknown member for ' + seat);
    return id;
  }
  const ids = {
    motion: identify('motion'),
    opposition: identify('opposition'),
    speaker: identify('speaker'),
  };
  if (new Set(Object.values(ids)).size !== seats.length)
    throw new Error('Each office requires a distinct member');
  return ids;
}

export function desksFor(ids: Assignments): DeskHeights {
  return {
    motion: roster[ids.motion].desk,
    opposition: roster[ids.opposition].desk,
    speaker: roster[ids.speaker].desk,
  };
}

export function handContacts(id: MemberID): Point[] {
  const { hands, desk } = roster[id];
  return hands.map((x) => [x, desk + 0.006, desk === deskHeight.high ? 0.73 : 0.66]);
}
