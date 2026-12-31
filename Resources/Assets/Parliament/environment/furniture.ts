import { SphereGeometry } from 'three';
import { stations, standardDesks } from '../stage';
import { frame, lamp, panel, shadow } from './details';
import { gavel } from './gavel';
import type { Workshop } from './workshop';

function chair(w: Workshop, throne: boolean) {
  const m = w.m;
  const width = throne ? 1.46 : 0.85;
  const height = throne ? 2.35 : 1.35;
  w.pad(m.leather, [0, 0.5, 0], [width, 0.185, 0.75]);
  w.box(m.dark, [0, 0.37, 0], [width, 0.13, 0.74]);
  w.pad(m.walnut, [0, height / 2 + 0.23, -0.37], [width, height - 0.42, 0.19]);
  w.pad(throne ? m.throne : m.tufted, [0, height / 2 + 0.206, -0.231], [width - 0.116, height - 0.586, 0.199]);
  for (const sign of [-1, 1]) {
    const x = sign * (width / 2 - 0.047);
    w.post(m.moulding, [x, height / 2, -0.32], 0.052, height + 0.145);
    w.ball(m.brass, [x, height + 0.122, -0.32], 0.077);
    w.post(m.walnut, [x, 0.39, 0.29], 0.048, 0.78);
    w.pad(m.moulding, [x, 0.777, 0], [0.126, 0.103, 0.83]);
    w.ball(m.brass, [x, 0.728, 0.36], 0.056);
    for (let i = 0.65; i < height - 0.08; i += 0.09) w.ball(m.brass, [x * 0.917, i, -0.157], 0.015);
    if (throne) {
      w.box(m.moulding, [sign * 0.313, height + 0.035, -0.31], [0.73, 0.116, 0.16], -sign * 0.24);
      w.ball(m.brass, [sign * 0.13, height + 0.167, -0.304], 0.121, 0.094);
    }
  }
  if (throne) {
    for (let i = -2; i <= 2; i++) {
      w.box(
        m.bronze,
        [0.077 * i, height + 0.205, -0.146],
        [0.071, 0.28 - 0.047 * Math.abs(i), 0.069],
        -i * 0.293,
      );
    }
    w.ball(m.gilt, [0, height + 0.165, -0.096], 0.091);
    for (let j = 0; j < 3; j++) {
      for (let i = -1; i <= 1; i++) w.ball(m.bronze, [0.348 * i, 0.945 + 0.445 * j, -0.116], 0.018);
    }
  }
  shadow(w, [0, 0.009, 0], width * 2, 1.93);
}

function desk(
  w: Workshop,
  width: number,
  height: number,
  depth: number,
  blotter = w.m.blotter,
  rim = w.m.moulding,
) {
  const m = w.m;
  w.box(m.walnut, [0, height / 2, 0], [width, height, depth]);
  w.box(m.dark, [0, 0.069, 0], [width + 0.12, 0.138, depth + 0.117]);
  w.box(m.moulding, [0, 0.147, 0], [width + 0.064, 0.047, depth + 0.06]);
  w.box(m.dark, [0, height - 0.084, 0], [width + 0.077, 0.127, depth + 0.072]);
  w.box(m.brass, [0, height - 0.061, 0], [width + 0.101, 0.014, depth + 0.095]);
  w.box(rim, [0, height - 0.021, 0], [width + 0.15, 0.043, depth + 0.153]);
  w.box(blotter, [0, height, 0], [width - 0.061, 0.009, depth - 0.082]);
  for (const s of [-1, 1]) {
    w.at([0, 0, 0], (s * Math.PI) / 2, () =>
      panel(w, 0, height / 2, width / 2 + 0.013, depth - 0.177, height - 0.416),
    );
    w.at([0, 0, 0], s > 0 ? 0 : Math.PI, () => {
      const count = width > 2 ? 3 : 1;
      const span = (width - 0.15) / count;
      for (let i = 0; i < count; i++) {
        panel(w, span * (i - (count - 1) / 2), height / 2, depth / 2 + 0.012, span - 0.07, height - 0.407);
      }
      for (const side of [-1, 1]) {
        w.box(m.moulding, [side * (width / 2 - 0.05), height / 2, depth / 2], [0.091, height - 0.27, 0.071]);
        w.box(m.brass, [side * (width / 2 - 0.05), height / 2, depth / 2 + 0.04], [0.015, height - 0.32, 0.017]);
      }
    });
  }
  shadow(w, [0, 0.01, 0], width * 1.86, depth * 2.73);
}

const shade = new SphereGeometry(1, 28, 10, 0, 2 * Math.PI, 0, Math.PI / 2);

function banker(w: Workshop) {
  const m = w.m;
  w.post(m.bronze, [0, 0.024, 0], 0.097, 0.039);
  w.ball(m.brass, [0, 0.048, 0], 0.083, 0.034);
  w.post(m.brass, [0, 0.209, 0], 0.018, 0.337);
  w.ball(m.brass, [0, 0.125, 0], 0.032, 0.068);
  w.part(shade, m.emerald, [0, 0.422, -0.04], [0.224, 0.144, 0.137]);
  w.ball(m.gilt, [0, 0.42, -0.04], 0.225, 0.009, 0.135);
  w.ball(m.opal, [0, 0.405, -0.04], 0.158, 0.042, 0.096);
  w.ball(m.brass, [0, 0.574, -0.04], 0.022);
  w.post(m.brass, [0.144, 0.332, -0.053], 0.004, 0.142);
  w.ball(m.brass, [0.144, 0.252, -0.053], 0.01);
  shadow(w, [0, 0.007, 0], 0.382, 0.33);
}

function files(w: Workshop, count: number) {
  const m = w.m;
  shadow(w, [0, 0.009, 0], 0.77, 0.61);
  for (let i = 0; i < count; i++) {
    w.at([0.016 * Math.sin(i * 8), 0.01 + i * 0.067, 0.014 * Math.cos(i * 3)], 0.091 * Math.sin(i * 9), () => {
      w.box(m.paper, [0, 0.03, 0], [0.401, 0.058, 0.295]);
      w.box(m.kraft, [0, 0.062, 0], [0.418, 0.01, 0.304]);
      w.box(m.ribbon, [0.03, 0.033, 0], [0.023, 0.071, 0.31]);
      w.box(m.ribbon, [0, 0.033, 0.006], [0.422, 0.07, 0.018]);
    });
  }
}

export function furniture(w: Workshop, desks = standardDesks) {
  const m = w.m;
  const { speaker, minister } = stations;
  w.at(speaker.origin, speaker.yaw, () => {
    chair(w, true);
    w.at([0, 0, 1], 0, () => {
      const top = desks.speaker;
      desk(w, 3.45, top, 0.97);
      for (const s of [-1, 1]) lamp(w, s * 1.388, top + 0.002, 0, 1.18, true);
      w.at([0.42, top + 0.04, 0], 0, () => {
        w.post(m.dark, [0, 0, 0], 0.141, 0.072);
        w.post(m.brass, [0, 0.004, 0], 0.142, 0.013);
        w.place(gavel(m), [0, 0.036, 0], 0.28);
      });
      w.box(m.paper, [0, top + 0.011, 0.045], [0.401, 0.011, 0.311]);
    });
  });

  for (const office of ['motion', 'opposition'] as const) {
    const { origin, yaw } = stations[office];
    const side = office === 'motion' ? 1 : -1;
    w.at(origin, yaw, () => {
      chair(w, false);
      w.at([0, 0, 0.868], 0, () => {
        const top = desks[office];
        desk(w, 2.22, top, 0.932);
        w.at([-side * 0.91, top, 0.21], 0, () => banker(w));
        w.at([side * 0.811, top, -0.19], 0, () => files(w, 5));
        w.at([side * 0.844, top, 0.18], 0.032, () => files(w, 9));
        w.at([side * 0.35, top, 0.265], 0.106, () => files(w, 3));
        w.box(m.paper, [0, top + 0.01, -0.216], [0.31, 0.01, 0.241]);
        w.post(m.brass, [-side * 0.6, top + 0.039, -0.024], 0.05, 0.071);
        w.post(m.onyx, [-side * 0.6, top + 0.076, -0.024], 0.038, 0.008);
        w.box(m.onyx, [-side * 0.59, top + 0.152, -0.024], [0.012, 0.171, 0.012], -side * 0.14);
        w.box(m.gilt, [-side * 0.58, top + 0.235, -0.024], [0.014, 0.034, 0.014], -side * 0.14);
      });
    });
  }
  w.at(minister.origin, minister.yaw, () => {
    w.at([0, 0, 0.702], 0, () => {
      // A matte lectern avoids a strong reflection across the Minister's hands.
      const rim = m.moulding.clone();
      rim.roughness = 0.86;
      const mat = m.blotter.clone();
      mat.roughness = 1;
      desk(w, 1.245, 1.074, 0.685, mat, rim);
      for (const s of [-1, 1]) {
        w.box(m.brass, [0, 1.078, s * 0.305], [1.21, 0.003, 0.012]);
        w.box(m.brass, [s * 0.599, 1.078, 0], [0.012, 0.003, 0.61]);
      }
      frame(w, m.bronze, 0, 0.55, 0.402, 0.943, 0.43, 0.018);
    });
  });
}
