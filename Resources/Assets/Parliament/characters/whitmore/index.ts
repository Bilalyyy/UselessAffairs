import { Sculpt } from '../sculpt';
import { portrait } from './portrait';
import { tailoring } from './tailoring';

export function whitmore() {
  const sculpt = new Sculpt();
  tailoring(sculpt);
  portrait(sculpt);
  const member = sculpt.finish();
  member.name = 'Sir_Reginald_Whitmore';
  return member;
}
