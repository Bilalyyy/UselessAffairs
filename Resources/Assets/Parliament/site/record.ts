import { resolveCast } from '../preview/roster';
import type { Sitting } from '../preview/stage';

// Leaf escapes each field. Read plain text once, never markup or URL overrides.
export function readSitting(record: HTMLElement): Sitting {
  const { sitting, motion, opposition, speaker } = record.dataset;
  const number = Number(sitting);
  const question = record.querySelector('h1')?.textContent;
  const lines = Array.from(record.querySelectorAll('ol > li'), (item) => item.textContent ?? '');
  if (
    !Number.isSafeInteger(number) ||
    number <= 0 ||
    !question?.trim() ||
    !motion ||
    !opposition ||
    !speaker ||
    lines.length !== 5 ||
    lines.some((line) => !line.trim())
  ) {
    throw new Error('Incomplete public record');
  }
  const cast = { motion, opposition, speaker };
  resolveCast(cast);
  return { number, question, cast, lines: [lines[0], lines[1], lines[2], lines[3], lines[4]] };
}
