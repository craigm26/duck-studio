// The desktop half of the shared-files contract.
//
// StudioKit's BrowserFilesTests prove the iPhone app opens these fixtures. This
// proves the desktop reads them, and writes files of the same shape back.
import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { VOCAB, fromFile, intentFile, mirrored, motionTrack, readPose, summary, toFile, uniqueName, type Robot } from '../src/lib/poses';

const FIX = join(__dirname, '../../StudioKit/Tests/StudioKitTests/Fixtures/desktop');
const C = JSON.parse(readFileSync(join(__dirname, '../public/bench/duckkit-constants.json'), 'utf8'));
const keep = C.jointNames.map((_: string, i: number) => i).filter((i: number) => C.jointNames[i] !== 'mouth');
const pick = (a: number[]) => keep.map((i: number) => a[i]);
const robot: Robot = {
  names: pick(C.jointNames), home: pick(C.homePose), lo: pick(C.rangeLo), hi: pick(C.rangeHi),
  allNames: C.jointNames, allHome: C.homePose,
};

describe('duck-pose/1', () => {
  const text = readFileSync(join(FIX, 'browser.duckpose'), 'utf8');

  it('opens the pose the browser wrote', () => {
    const p = readPose(robot, text);
    expect(p.name).toBe('Wing up');
    expect(summary(robot, fromFile(robot, p))).toBe('neck +20°, left knee +20°');
  });

  it('writes back the same fields, mouth at rest', () => {
    const p = readPose(robot, text);
    const out = toFile(robot, p.name, p.about, fromFile(robot, p), p.source, p.id);
    expect(Object.keys(out).sort()).toEqual(Object.keys(JSON.parse(text)).sort());
    expect(Object.keys(out.angles).sort()).toEqual([...C.jointNames].sort());
    expect(out.angles.mouth).toBe(C.homePose[C.jointNames.indexOf('mouth')]);
    for (const n of robot.names) expect(out.angles[n]).toBeCloseTo(p.angles[n], 6);
  });

  it('refuses a joint the robot does not have', () => {
    const bad = JSON.parse(text); bad.angles.tail = 1;
    expect(() => readPose(robot, JSON.stringify(bad))).toThrow(/not a joint/);
  });

  it('mirroring twice is the identity', () => {
    const q = fromFile(robot, readPose(robot, text));
    mirrored(robot, mirrored(robot, q)).forEach((v, k) => expect(v).toBeCloseTo(q[k], 9));
  });

  it('names stay unique, ignoring case and separators', () => {
    const p = readPose(robot, text);
    expect(uniqueName([p], 'wing_up')).toBe('wing_up 2');
  });
});

describe('duck-intent/2', () => {
  it('has the fields the browser file has, and starts and ends standing', () => {
    const shipped = JSON.parse(readFileSync(join(FIX, 'browser.duckintent'), 'utf8'));
    const p = readPose(robot, readFileSync(join(FIX, 'browser.duckpose'), 'utf8'));
    const track = motionTrack(robot, [p], [p.id], 0.8, 0.3);
    const out = intentFile(robot, track, 'Test', 'note');
    expect(Object.keys(out).sort()).toEqual(Object.keys(shipped).sort());
    expect(out.hz).toBe(50);
    expect(out.frames.length).toBe(Math.round(track[track.length - 1].t * 50) + 1);
    out.frames[0].forEach((v, k) => expect(v).toBeCloseTo(robot.home[k], 4));
    out.frames[out.frames.length - 1].forEach((v, k) => expect(v).toBeCloseTo(robot.home[k], 4));
  });
});

describe('joint words', () => {
  it('are the vendored chat vocabulary, in the same order', async () => {
    const chat = await import('../public/bench/chat.mjs');
    expect(VOCAB).toEqual(chat.VOCAB);
  });
});
