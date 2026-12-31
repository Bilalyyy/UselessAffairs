import { CircleGeometry, CylinderGeometry, RingGeometry } from 'three';
import { dais } from '../stage';
import { crest, frame, lamp, panel, shadow } from './details';
import type { Workshop } from './workshop';

const arch = new RingGeometry(0.86, 0.96, 36, 1, 0, Math.PI);
const glass = new CircleGeometry(0.87, 36, 0, Math.PI);
const shaft = new CylinderGeometry(0.368, 0.437, 5.65, 32);

function windowBay(w: Workshop, x: number) {
  const m = w.m;
  const y = 7.12;
  w.box(m.glass, [x, 5.8, 0.16], [1.74, 2.66, 0.06]);
  w.part(glass, m.sky, [x, y, 0.191]);
  w.part(arch, m.ivory, [x, y, 0.2]);
  w.part(arch, m.travertine, [x, y, 0.18], [1.09, 1.09, 1]);
  for (const s of [-1, 1]) {
    w.box(m.ivory, [x + s * 0.93, 5.8, 0.21], [0.14, 2.65, 0.21]);
    w.box(m.travertine, [x + s * 0.95, y, 0.24], [0.22, 0.13, 0.24]);
  }
  for (let i = -2; i <= 2; i++) {
    const offset = i * 0.29;
    const h = 2.65 + Math.sqrt(0.87 ** 2 - offset ** 2);
    w.box(m.bronze, [x + offset, 4.47 + h / 2, 0.205], [0.034, h, 0.05]);
  }
  for (let i = 0; i < 8; i++) {
    w.box(m.bronze, [x, y - (i - 1) * 0.432, 0.21], [i ? 1.77 : 1.51, 0.033, 0.053]);
  }
  w.box(m.ivory, [x, 4.45, 0.245], [2.17, 0.16, 0.33]);
}

// The rear and the two chamfered corners keep the side galleries in view
// even from the central lectern. Distances are measured along each wall.
function wall(w: Workshop, length: number, windows = false) {
  const m = w.m;
  w.box(m.inset, [0, 4.35, -0.12], [length, 8.7, 0.24]);
  const bays = Math.round(length / 2.7);
  const span = length / bays;
  for (let i = 0; i < bays; i++) {
    const x = -length / 2 + (i + 0.5) * span;
    panel(w, x, 2.44, 0.012, span - 0.24, 2.45);
    if (windows) windowBay(w, x);
    else {
      panel(w, x, 6.18, 0.016, span - 0.38, 3.63);
      frame(w, m.bronze, x, 6.18, 0.055, span - 0.71, 3.32, 0.023);
      lamp(w, x, 5.54, 0.31, 1.08);
      w.box(m.brass, [x, 5.54, 0.19], [0.085, 0.09, 0.42]);
    }
    const end = x - span / 2;
    w.box(m.walnut, [end, 4.25, 0.105], [0.22, 8.5, 0.21]);
    w.box(m.moulding, [end, 6.15, 0.23], [0.105, 3.91, 0.052]);
    for (const y of [4.18, 8.17]) w.box(m.bronze, [end, y, 0.18], [0.42, 0.16, 0.37]);
  }
  for (const y of [3.51, 4.04, 8.27, 8.52]) {
    w.box(m.dark, [0, y, 0.205], [length + 0.19, 0.19, 0.45]);
    w.box(m.moulding, [0, y + 0.08, 0.35], [length + 0.27, 0.083, 0.25]);
    w.box(m.bronze, [0, y - 0.09, 0.424], [length + 0.22, 0.025, 0.044]);
  }
}

function column(w: Workshop, x: number) {
  const m = w.m;
  const z = -6.56;
  w.box(m.travertine, [x, 0.78, z], [1.18, 1.56, 1.19]);
  w.box(m.ivory, [x, 1.61, z], [1.33, 0.21, 1.33]);
  w.part(shaft, m.ivory, [x, 4.915, z]);
  for (let i = 0; i < 22; i++) {
    w.at([x, 0, z], (2 * Math.PI * i) / 22, () => {
      w.part(shaft, m.ivory, [0, 4.915, 0.39], [0.118, 0.99, 0.118], [-0.012, 0, 0]);
      w.ball(m.bronze, [0, 7.99, 0.478], 0.082, 0.23, 0.093);
    });
  }
  for (const [height, r, h] of [
    [1.8, 0.61, 0.19],
    [1.94, 0.53, 0.11],
    [2.04, 0.5, 0.09],
    [7.77, 0.47, 0.12],
    [7.9, 0.5, 0.12],
    [8.17, 0.61, 0.12],
  ])
    w.post(m.ivory, [x, height, z], r, h);
  for (const y of [1.91, 2.11, 7.68, 8.24]) w.post(m.gilt, [x, y, z], y < 3 ? 0.53 : 0.475, 0.038);
  w.box(m.ivory, [x, 8.35, z], [1.33, 0.22, 1.33]);
}

function rostrum(w: Workshop) {
  const m = w.m;
  w.box(m.dark, [0, dais / 2, -5.89], [7.3, dais, 3.6]);
  w.box(m.carpet, [0, dais - 0.02, -5.89], [7.28, 0.04, 3.6]);
  for (let i = 0; i < 5; i++) {
    const y = (dais * (i + 1)) / 5;
    const z = -2.955 - i * 0.32;
    const width = 6.85 - i * 0.24;
    w.box(m.travertine, [0, y / 2 - 0.02, z], [width, y, 0.345]);
    w.box(m.ivory, [0, y - 0.028, z + 0.018], [width + 0.04, 0.056, 0.362]);
    for (const s of [-1, 1]) {
      w.box(m.navy, [s * 2.22, y - 0.093, z], [0.66, 0.203, 0.408]);
      w.box(m.brass, [s * 2.22, y, z + 0.205], [0.67, 0.018, 0.018]);
    }
  }
  for (const s of [-1, 1]) {
    column(w, 3.25 * s);
    for (let i = 0; i <= 5; i++) {
      const x = s * (3.47 - i * 0.12),
        y = i * 0.2,
        z = -2.84 - i * 0.32;
      w.box(m.walnut, [x, (y + 0.94) / 2, z], [0.32, y + 0.94, 0.38]);
      w.box(m.moulding, [x, y + 0.94, z], [0.4, 0.087, 0.42]);
      if (i % 2 === 0) w.ball(m.brass, [x, y + 1.08, z], 0.098);
    }
  }
  for (const s of [-1, 1]) {
    panel(w, 1.95 * s, 1.97, -7.04, 1.13, 1.49);
    w.box(m.moulding, [s * 2.12, 2.772, -6.98], [1.55, 0.089, 0.247]);
    w.box(m.walnut, [s * 2.35, 3.16, -7.016], [0.156, 4.06, 0.19]);
  }
  w.box(m.dark, [0, 5.02, -7.38], [5.58, 6.9, 0.36]);
  w.box(m.navy, [0, 5.44, -7.135], [4.51, 5.22, 0.16]);
  frame(w, m.gilt, 0, 5.44, -7.03, 4.46, 5.18, 0.057);
  frame(w, m.bronze, 0, 5.44, -7.04, 4.28, 5, 0.02);
  for (const s of [-1, 1]) {
    w.box(m.moulding, [s * 2.48, 5.42, -7.03], [0.24, 5.82, 0.36]);
    w.ball(m.brass, [s * 2.48, 8.26, -7.03], 0.157);
  }
  crest(w, 5.11, -6.986);
  for (const y of [8.02, 8.17, 8.39]) w.box(m.moulding, [0, y, -7], [5.46, 0.14, 0.49]);
  for (const s of [-1, 1]) w.box(m.walnut, [1.3 * s, 8.53, -6.8], [2.91, 0.3, 0.58], -s * 0.31);
  for (let i = -10; i <= 10; i++) {
    w.box(m.bronze, [0.241 * i, 7.986, -6.82], [0.13, 0.13, 0.22]);
  }
  w.at([0, 8.309, -6.7], 0, () => {
    for (let i = 0; i < 12; i++) {
      const a = (i * Math.PI) / 6;
      w.box(m.bronze, [0.213 * Math.sin(a), 0.213 * Math.cos(a), 0], [0.09, 0.245, 0.081], -a);
    }
  });
  w.ball(m.brass, [0, 8.309, -6.665], 0.156);
  shadow(w, [0, 0.007, -2.9], 9, 1.39);
}

export function architecture(w: Workshop) {
  const m = w.m;
  w.box(m.carpet, [0, -0.062, 0], [17.2, 0.124, 20]);
  for (const s of [-1, 1]) {
    for (const x of [1.35, 1.43]) w.box(m.gilt, [x * s, 0.003, 3], [0.029, 0.005, 11.6]);
    w.box(m.ivory, [s * 4.81, 0.001, 0], [1.8, 0.003, 16]);
    w.at([s * 6.4, 0, -5.5], (-s * Math.PI) / 4, () => wall(w, 5.96, s < 0));
    w.at([s * 8.5, 0, 3.4], (-s * Math.PI) / 2, () => wall(w, 13.62, s < 0));
  }
  w.at([0, 0, -7.6], 0, () => wall(w, 8.62));
  w.at([0, 0, 10.2], Math.PI, () => wall(w, 17.02));
  w.box(m.dark, [0, 8.84, 0], [17, 0.32, 21]);
  for (let i = -4; i <= 4; i++) {
    w.box(m.walnut, [i * 2, 8.59, 0], [0.19, 0.25, 21]);
    w.box(m.moulding, [0, 8.63, i * 2], [17, 0.23, 0.22]);
  }
  rostrum(w);
}
