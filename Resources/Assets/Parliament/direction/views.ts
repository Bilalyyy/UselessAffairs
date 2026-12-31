import { stations, type Office, type Point } from '../stage';

export interface Shot {
  name: string;
  office?: Office;
  eye: Point;
  focus: Point;
  fov: number;
}

function portrait(office: Office, name: string, eye: Point, fov: number): Shot {
  const [x, y, z] = stations[office].origin;
  return { office, name, eye, focus: [x, y + (office === 'speaker' ? 1.46 : 1.26), z], fov };
}

export const shots: Shot[] = [
  { name: 'Public gallery', eye: [0, 2.25, 8.52], focus: [0, 2.35, -3], fov: 43 },
  portrait('motion', 'The Motion', [0.47, 1.62, 2.86], 35),
  portrait('speaker', 'The Speaker', [0, 2.535, -1.61], 19.75),
  portrait('opposition', 'The Opposition', [-0.47, 1.62, 2.86], 35),
  portrait('minister', 'The Minister', [0, 1.48, -0.77], 35),
];
