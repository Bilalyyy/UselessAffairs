// Metres, Y up. A performer faces local +Z. Coordinates mark the floor
// below the seat (or the feet at the lectern), never the front of a desk.
export type Point = [number, number, number];
export interface Station {
  origin: Point;
  yaw: number;
}

export const dais = 1;
const inward = Math.PI / 2 - 0.24;

export const stations = {
  speaker: { origin: [0, dais, -5.83], yaw: 0 },
  motion: { origin: [-3.5, 0, 0.31], yaw: inward },
  opposition: { origin: [3.5, 0, 0.31], yaw: -inward },
  minister: { origin: [0, 0, 4.22], yaw: Math.PI },
} satisfies Record<string, Station>;

export type Office = keyof typeof stations;

// The timber surface sits 4.5 mm below the top of the leather blotter.
// Adjust the furniture to the performer so feet and seat stay grounded.
export const deskHeight = { low: 0.914, high: 1.01 } as const;
export type DeskHeights = Readonly<Record<Exclude<Office, 'minister'>, number>>;
export const standardDesks: DeskHeights = {
  motion: deskHeight.low,
  opposition: deskHeight.low,
  speaker: deskHeight.high,
};
