// Portrait placement belongs to the preview. The parliamentary draw remains
// free to appoint any member to any office.
export const roster = {
  'sir-reginald-whitmore': { name: 'Sir Reginald Whitmore', hands: [-0.28, 0.28] },
  'margaret-holloway': { name: 'Margaret Holloway', hands: [0.21] },
  'eleanor-pritchard': { name: 'Eleanor Pritchard', hands: [0.14, -0.17] },
  'arthur-pennington': { name: 'Arthur Pennington', hands: [0.21] },
  'edmund-blackwell': { name: 'Edmund Blackwell', hands: [0.21] },
  'beatrice-ashford': { name: 'Beatrice Ashford', hands: [0.21] },
  'winston-fairchild': { name: 'Winston Fairchild', hands: [0.21] },
  'victoria-langley': { name: 'Victoria Langley', hands: [0.21, -0.23] },
  'harold-finch': { name: 'Harold Finch', hands: [0.21] },
  'florence-beckett': { name: 'Florence Beckett', hands: [0.21] },
} as const;

export type MemberID = keyof typeof roster;
export const memberIDs = Object.keys(roster) as MemberID[];

export function portraitID(hash: string): MemberID {
  const value = hash.slice(1);
  return memberIDs.find((id) => id === value) ?? 'arthur-pennington';
}
