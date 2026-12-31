import assert from 'node:assert/strict';
import test from 'node:test';
import { AnimationMixer, LoopOnce } from 'three';
import { DebatePlayer } from '../debate/player';
import { captions } from '../debate/captions';
import { toast } from '../debate/toast';
import { AnimationDirector } from '../direction/animation';
import { seatedClips } from '../animation/seated';
import { impatient, sceptical, solemn } from '../animation/personalities';
import { seatedSkeleton } from '../characters/rig';

test('the chamber holds for three seconds before the full five-second question', () => {
  const player = new DebatePlayer(toast);
  assert.equal(player.moment.caption, '');
  player.seek(2.99);
  player.toggle();
  player.advance(10);
  assert.equal(player.moment.caption, '');
  player.seek(3);
  assert.equal(player.moment.caption, toast.question);
  player.seek(7.99);
  assert.equal(player.moment.caption, toast.question);
  player.seek(8);
  assert.equal(player.moment.floor, 'motion');
  player.restart();
  assert.equal(player.moment.caption, '');
});

test('automatic replay reads the question and the five speeches in full, in order', () => {
  const player = new DebatePlayer(toast);
  assert.equal(player.duration, 95);
  const turns = [];
  const reactions = new Set();
  for (let frame = 0; frame < player.duration * 24; frame++) {
    const { floor, turn, caption, reaction } = player.moment;
    if (floor) {
      const speech = (turns[turn - 1] ??= { floor, pages: [] });
      if (speech.pages.at(-1) !== caption) speech.pages.push(caption);
      assert.equal(speech.floor, floor);
      if (reaction) {
        assert.notEqual(reaction.seat, floor);
        reactions.add(reaction.seat);
      }
    }
    player.advance(1 / 24);
  }
  player.advance(1);
  assert.deepEqual(
    turns.map((t) => t.floor),
    ['motion', 'opposition', 'motion', 'opposition', 'speaker'],
  );
  assert.deepEqual(
    turns.map((t) => t.pages.join(' ')),
    toast.lines,
  );
  assert.deepEqual([...reactions], ['opposition', 'motion', 'speaker']);
  assert.equal(player.ended, true);
  assert.equal(player.paused, true);
  assert.equal(player.moment.floor, undefined);
  player.toggle();
  assert.equal(player.paused, false);
  assert.equal(player.time, 0);
});

test('pause, seek, late frames and replay all use the same clock', () => {
  const player = new DebatePlayer(toast);
  player.advance(19);
  const cutaway = player.moment;
  assert.equal(cutaway.reaction.seat, 'opposition');
  player.toggle();
  player.advance(40);
  assert.deepEqual(player.moment, cutaway);
  player.seek(player.duration - 13);
  assert.equal(player.moment.floor, 'speaker');
  assert.equal(player.paused, true);
  player.seek(19);
  assert.deepEqual(player.moment, cutaway);
  player.toggle();
  player.advance(6);
  assert.equal(player.moment.floor, 'opposition');
  player.seek(-10);
  assert.equal(player.time, 0);
  player.seek(150);
  assert.equal(player.time, player.duration);
});

test('invalid transcripts are rejected and debate length remains bounded', () => {
  for (const lines of [[], ['x', 'x', 'x', 'x', ' ']])
    assert.throws(() => new DebatePlayer({ ...toast, lines }), /five/);
  const short = new DebatePlayer({ ...toast, lines: Array(5).fill('Order.') });
  assert.equal(short.duration, 38);
  short.seek(9);
  assert.equal(short.moment.reaction, undefined);
  const long = new DebatePlayer({ ...toast, lines: Array(5).fill('word '.repeat(95)) });
  assert.equal(long.duration, 98);
  long.seek(97.99);
  assert.equal(long.moment.floor, 'speaker');
});

test('compressed turns change on the same whole seconds as the parliamentary record', () => {
  // Before compression these speeches last 17, 20, 16, 21 and 26 seconds.
  const lines = [48, 57, 46, 61, 75].map((count) => 'word '.repeat(count));
  const player = new DebatePlayer({ ...toast, lines });
  assert.equal(player.duration, 98);
  for (const [turn, second] of [8, 23, 41, 56, 75, 98].entries()) {
    player.seek(second - 0.01);
    assert.equal(player.moment.turn, turn);
    player.seek(second);
    assert.equal(player.moment.turn, turn + 1);
  }
});

test('subtitle breaks preserve every word even for an oversized word', () => {
  for (const line of [...toast.lines, 'Order.', 'Order. ' + 'a'.repeat(105) + ' Order.']) {
    const pages = captions(line.split(' '));
    assert.equal(pages.map((page) => page.text).join(' '), line);
    assert.equal(pages.at(-1).until, 1);
    for (const [i, page] of pages.entries()) {
      assert.ok(page.until > (pages[i - 1]?.until ?? 0));
      assert.ok(page.text.length <= 80 || !page.text.includes(' '));
    }
  }
});

test('seeking into a reaction restores all three poses and leaves manual gestures usable', () => {
  const player = new DebatePlayer(toast);
  for (const [seat, profile] of [
    ['motion', impatient],
    ['opposition', sceptical],
    ['speaker', solemn],
  ]) {
    const skeleton = seatedSkeleton();
    const mixer = new AnimationMixer(skeleton.bones[0]);
    const clips = seatedClips(profile);
    const actions = {
      listening: mixer.clipAction(clips.listening),
      speaking: mixer.clipAction(clips.speaking).setLoop(LoopOnce, 1),
      indignation: mixer.clipAction(clips.indignation).setLoop(LoopOnce, 1),
    };
    const director = new AnimationDirector(mixer, actions);
    function sample(seconds) {
      player.seek(seconds);
      director.pose(seat, player.moment, seconds);
      return skeleton.bones.map((bone) => bone.quaternion.toArray());
    }
    const original = sample(18.48);
    assert.equal(actions.listening.isScheduled(), true);
    assert.equal(actions.speaking.isScheduled(), seat === 'motion');
    assert.equal(actions.indignation.isScheduled(), seat === 'opposition');
    if (seat === 'opposition') assert.ok(skeleton.getBoneByName('handR').rotation.z > 0.1);
    sample(32);
    sample(73);
    sample(90);
    assert.deepEqual(sample(18.48), original);
    sample(player.duration);
    assert.equal(actions.speaking.isScheduled(), false);
    assert.equal(actions.indignation.isScheduled(), false);
    mixer.stopAllAction();
    actions.speaking.reset().play();
    mixer.update(0.28);
    assert.ok(skeleton.getBoneByName('jaw').rotation.x > 0.1);
  }
});
