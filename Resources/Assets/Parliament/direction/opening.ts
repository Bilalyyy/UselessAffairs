import { MathUtils } from 'three';
import type { Shot } from './views';
import { stations } from '../stage';

const { smoothstep, lerp } = MathUtils;
// The soundtrack and the two exported clips share this clock. The hatch
// runs for 1.2 s before the cymbalist takes over.
const unlock = 6.33;
const cut = unlock + 0.6;
const firstStrike = unlock + 1.2 + 0.81;
const secondStrike = unlock + 1.2 + 1.47;
const fadeStart = secondStrike + 0.5;
export const openingDuration = fadeStart + 0.5;
const z = stations.minister.origin[2];

// Each shot tracks a physical height on the lectern axis. Keep an independent
// horizontal framing limit so the cymbals stay visible in portrait windows.
function framing(distance: number, height: number, fov: number, width: number): Shot {
  return {
    name: 'Opening address',
    eye: [0, height + 0.016, z - distance],
    focus: [0, height, z],
    fov,
    minimumHorizontalFov: width,
  };
}

function cameraAt(t: number, reduced: boolean) {
  if (reduced) return t < cut ? framing(4.96, 1.52, 14, 15.6) : framing(2.4, 1.37, 10.4, 10);
  // Leave room around the open doors. The first clash cues a faster
  // push that settles on the second clash, before the arms recoil.
  const approach = smoothstep(t, 0, 1.72);
  const tilt = smoothstep(t, 2.85, unlock);
  const glide = smoothstep(t, 4.9, secondStrike);
  const accent = smoothstep(t, firstStrike, secondStrike);
  const distance = lerp(4.98, 3.45, approach) - 0.57 * tilt - 0.23 * glide - 0.34 * accent;
  const height = lerp(1.477, 1.818, approach) - 0.442 * tilt - 0.016 * glide - 0.011 * accent;
  const fov = lerp(15.4, 7.35, approach) + 3.75 * tilt - 0.85 * glide - 2.25 * accent;
  const width = lerp(15.6, 6.3, approach) + 5 * tilt - 1.2 * glide - 3 * accent;
  return framing(distance, height, fov, width);
}

// Absolute time also drives the manual preview's exported clips. A late
// frame can sample either impact without starting another independent timer.
export function openingAt(seconds: number, reduced = false) {
  const t = MathUtils.clamp(seconds, 0, openingDuration);
  const syllable = (centre: number, duration: number) => 1 - smoothstep(Math.abs(t - centre), 0, duration);
  const speaking = t >= 1.18 && t < 2.85;
  return {
    shot: cameraAt(t, reduced),
    // In reduced motion, show the open doors just before the arms lift.
    cabinetTime: reduced ? (t < cut ? 0 : 1.25) : Math.max(0, t - unlock),
    pitch: reduced ? 0 : 0.13 * (1 - smoothstep(t, 0.26, 1.09)) + 0.23 * smoothstep(t, 2.63, 3.43),
    eyes: reduced ? 1 : 0.14 + 2.2 * smoothstep(t, 0.38, 0.86),
    voice: reduced
      ? 0
      : syllable(1.26, 0.08) + syllable(1.44, 0.15) + syllable(1.67, 0.11) +
        syllable(1.91, 0.19) + syllable(2.21, 0.12) + syllable(2.49, 0.14) + syllable(2.64, 0.1),
    caption: speaking ? 'The House is now in session.' : '',
    effect: t >= firstStrike && t < openingDuration ? '[Cymbals clash twice]' : '',
    opacity: (reduced ? 1 : smoothstep(t, 0, 0.4)) * (1 - smoothstep(t, fadeStart, openingDuration)),
  };
}
