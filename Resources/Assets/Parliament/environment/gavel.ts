import type { Finishes } from './materials';
import { Workshop } from './workshop';

// Separate pivot at the striking face so the prop can leave the bench.
export function gavel(m: Finishes) {
  const w = new Workshop(m);
  w.post(m.walnut, [0, 0.078, 0], 0.065, 0.156);
  w.post(m.brass, [0, 0.078, 0], 0.069, 0.067);
  w.post(m.dark, [0, 0.154, 0], 0.076, 0.027);
  w.post(m.dark, [0, 0.014, 0], 0.076, 0.027);
  w.box(m.walnut, [0.18, 0.037, 0], [0.292, 0.04, 0.044], -0.2);
  w.ball(m.dark, [0.328, 0.007, 0], 0.031);

  const prop = w.finish();
  prop.name = 'gavel';
  return prop;
}
