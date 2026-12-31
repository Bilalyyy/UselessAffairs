import { stations, type Office, type Point } from '../stage';

export interface Shot {
  name: string;
  eye: Point;
  focus: Point;
  fov: number;
}

function portrait(office: Office, name: string, eye: Point, fov: number): Shot {
  const [x, y, z] = stations[office].origin;
  return { name, eye, focus: [x, y + 1.26, z], fov };
}

export const shots: Shot[] = [
  { name: 'Public gallery', eye: [0, 2.25, 8.52], focus: [0, 2.35, -3], fov: 43 },
  portrait('motion', 'The Motion', [0.47, 1.62, 2.86], 35),
  portrait('speaker', 'The Speaker', [0, 2.05, -0.48], 35),
  portrait('opposition', 'The Opposition', [-0.47, 1.62, 2.86], 35),
  portrait('minister', 'The Minister', [0, 1.48, -0.77], 35),
];
