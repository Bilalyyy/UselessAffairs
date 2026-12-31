import { lamp, panel, shadow } from './details';
import type { Workshop } from './workshop';

// Each bay follows a tangent to the same arc. A little overlap closes the
// outside edges of adjacent cornices without bending the seats or balusters.
function arc(
  w: Workshop,
  side: number,
  radius: number,
  bays: number,
  builder: (width: number, index: number) => void,
  sweep = 2.05,
) {
  const step = sweep / bays;
  for (let i = 0; i < bays; i++) {
    const angle = side * (Math.PI / 2 - sweep / 2 + (i + 0.5) * step);
    w.at([Math.sin(angle) * radius, 0, Math.cos(angle) * radius], angle + Math.PI, () =>
      builder(2 * Math.tan(step / 2) * radius, i),
    );
  }
}

export function galleries(w: Workshop) {
  const m = w.m;
  for (const s of [-1, 1]) {
    for (let row = 0; row < 4; row++) {
      const y = row * 0.47;
      arc(w, s, 5.04 + row * 0.867, 14 + row * 3, (span, index) => {
        w.box(m.dark, [0, y / 2 - 0.027, 0], [span * 1.11, y + 0.06, 0.96]);
        w.box(m.dark, [0, y + 0.605, -0.27], [span * 1.072, 1.21, 0.25]);
        w.pad(m.leather, [0, y + 0.46, 0.052], [span, 0.168, 0.58]);
        w.pad(m.tufted, [0, y + 0.868, -0.112], [span * 0.995, 0.744, 0.198], -0.09);
        w.box(m.moulding, [0, y + 1.256, -0.216], [span * 1.092, 0.083, 0.3]);
        w.box(m.bronze, [0, y + 1.212, -0.067], [span * 1.07, 0.02, 0.026]);
        w.ball(m.bronze, [0, y + 0.86, -0.012], 0.021);
        if (index % 4 === 0) {
          w.post(m.brass, [-span / 2, y + 1.325, -0.19], 0.041, 0.103);
          w.ball(m.brass, [-span / 2, y + 1.4, -0.19], 0.064);
        }
      });
    }
    arc(
      w,
      s,
      4.34,
      12,
      (span, i) => {
        w.box(m.walnut, [0, 0.367, 0], [span * 1.05, 0.74, 0.205]);
        panel(w, 0, 0.362, 0.11, span - 0.063, 0.539);
        w.box(m.moulding, [0, 0.786, 0], [span * 1.063, 0.1, 0.33]);
        w.box(m.walnut, [0, 0.836, 0], [span * 1.063, 0.053, 0.276]);
        w.box(m.brass, [0, 0.721, 0.134], [span * 1.034, 0.02, 0.023]);
        if (i % 3 === 0) w.ball(m.brass, [-span / 2, 0.939, 0], 0.08);
        shadow(w, [0, 0.008, 0.1], 1.55, 0.74);
      },
      1.78,
    );
    arc(w, s, 7.21, 14, (span, i) => {
      w.box(m.dark, [0, 3.43, -0.72], [span * 1.24, 0.35, 1.68]);
      panel(w, 0, 3.444, 0.132, span * 0.957, 0.29);
      w.box(m.moulding, [0, 3.21, 0.047], [span * 1.045, 0.12, 0.29]);
      w.box(m.brass, [0, 3.63, 0.092], [span, 0.049, 0.14]);
      w.box(m.moulding, [0, 4.27, 0.07], [span * 1.043, 0.1, 0.188]);
      for (let j = -2; j < 2; j++) {
        const x = (j * span) / 4;
        w.post(m.bronze, [x, 3.92, 0.081], j === -2 ? 0.044 : 0.02, 0.61);
        w.ball(m.brass, [x, 3.93, 0.081], 0.052, 0.093);
      }
      if (i % 3 === 1) lamp(w, 0, 4.32, 0.08, 0.92);
      else w.ball(m.brass, [0, 4.371, 0.08], 0.056);
    });
  }
}

// The public gallery closes the reverse shot behind the Minister. Its front
// rail stays below the sightline from the centre of the gallery.
export function publicGallery(w: Workshop) {
  const m = w.m;
  w.at([0, 0, 9.85], Math.PI, () => {
    for (let row = 0; row < 3; row++) {
      const y = 0.32 * row,
        z = 2.36 - row * 0.804;
      for (let i = -6; i <= 6; i++) {
        const x = i * 0.73;
        w.box(m.dark, [x, y / 2 + 0.26, z], [0.732, y + 0.52, 0.72]);
        w.pad(m.leather, [x, y + 0.546, z], [0.724, 0.126, 0.72]);
        w.pad(m.tufted, [x, y + 0.94, z - 0.23], [0.729, 0.785, 0.216], -0.125);
        w.box(m.moulding, [x, y + 1.35, z - 0.263], [0.733, 0.067, 0.225]);
      }
    }
    for (let i = -5; i <= 5; i++) {
      w.box(m.walnut, [i, 0.5, 3.04], [1, 1, 0.22]);
      panel(w, i, 0.51, 3.16, 0.943, 0.778);
      w.box(m.moulding, [i, 1.062, 3.04], [1, 0.124, 0.329]);
      w.box(m.bronze, [i, 0.975, 3.187], [1, 0.045, 0.045]);
      if (i % 2 !== 0) {
        w.post(m.bronze, [i, 1.16, 3.04], 0.063, 0.107);
        w.ball(m.brass, [i, 1.28, 3.04], 0.087);
      }
      w.at([0, 0.29, -0.34], 0, () => {
        w.box(m.walnut, [i, 3.096, 1.37], [1.001, 0.426, 2.02]);
        panel(w, i, 3.09, 2.392, 0.96, 0.37);
        w.box(m.moulding, [i, 2.85, 2.351], [1, 0.095, 0.226]);
        w.box(m.brass, [i, 3.32, 2.312], [1, 0.067, 0.102]);
        w.box(m.moulding, [i, 3.925, 2.312], [1, 0.125, 0.216]);
        for (let j = 0; j < 4; j++) {
          w.post(m.bronze, [i + j / 4 - 0.5, 3.61, 2.312], 0.024, 0.582);
          w.ball(m.brass, [i + j / 4 - 0.5, 3.62, 2.312], 0.044, 0.081);
        }
        if (i % 2) lamp(w, i, 3.98, 2.33, 1.01);
      });
      // Keep the central sightline clear behind the Minister’s head.
      if (i % 2 !== 0) {
        lamp(w, i, 2.007, 0.768, 0.87);
        w.box(m.brass, [i, 2.017, 0.357], [0.057, 0.063, 0.846]);
      }
    }
  });
}
