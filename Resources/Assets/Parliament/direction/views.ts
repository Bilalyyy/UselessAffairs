import { stations, type Office, type Point } from '../stage';

export interface Shot {
  name: string;
  office?: Office;
  eye: Point;
  focus: Point;
  fov: number;
  minimumHorizontalFov?: number;
}

function portrait(office: Office, name: string, eye: Point, fov: number): Shot {
  const [x, y, z] = stations[office].origin;
  const height = { minister: 1.451, speaker: 1.435, motion: 1.413, opposition: 1.413 };
  // The widest grip must fit at either bench, even at the end of a broadcast push.
  const minimumHorizontalFov = office === 'minister' ? 15.6 : 19;
  return { office, name, eye, focus: [x, y + height[office], z], fov, minimumHorizontalFov };
}

export const shots: Shot[] = [
  { name: 'Public gallery', eye: [0, 2.25, 8.52], focus: [0, 2.35, -3], fov: 43 },
  portrait('motion', 'The Motion', [0.47, 1.64, 2.86], 19.8),
  portrait('speaker', 'The Speaker', [0, 2.535, -1.61], 20.5),
  portrait('opposition', 'The Opposition', [-0.47, 1.64, 2.86], 19.8),
  portrait('minister', 'The Minister', [0, 1.56, -0.77], 13.55),
];

export const cabinetView: Shot = {
  name: 'Cabinet',
  eye: [0, 1.4, 1.82],
  focus: [0, 1.369, 4.22],
  fov: 10.3,
  minimumHorizontalFov: 16.8,
};
