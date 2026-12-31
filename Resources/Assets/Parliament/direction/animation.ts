import type { AnimationAction, AnimationMixer } from 'three';
import type { Moment, Seat } from '../debate/player';

interface Actions {
  listening: AnimationAction;
  speaking: AnimationAction;
  indignation: AnimationAction;
}

// Offset idle motion so the benches don't blink in unison.
const offsets = { motion: 0, opposition: 3.1, speaker: 7.35 };

function sample(action: AnimationAction, time: number) {
  if (!action.isScheduled()) action.play();
  action.paused = true;
  action.time = time;
}

export class AnimationDirector {
  constructor(
    private readonly mixer: AnimationMixer,
    private readonly actions: Actions,
  ) {}

  pose(seat: Seat, moment: Moment, time: number) {
    const { listening, speaking, indignation } = this.actions;
    sample(listening, (time + offsets[seat]) % listening.getClip().duration);
    if (moment.floor === seat) {
      // Fit whole articulation cycles to this intervention, ending at rest.
      const duration = speaking.getClip().duration;
      const cycles = Math.max(1, Math.round(moment.seconds / duration));
      sample(speaking, ((moment.progress * cycles) % 1) * duration);
    } else if (speaking.isScheduled()) speaking.stop();
    if (moment.reaction?.seat === seat) {
      sample(indignation, moment.reaction.progress * indignation.getClip().duration);
    } else if (indignation.isScheduled()) indignation.stop();
    this.mixer.update(0);
  }
}
