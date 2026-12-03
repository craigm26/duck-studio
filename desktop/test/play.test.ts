// The play modes, through this app's host, on a duck with no physics.
//
// The rules are duckbench's (the pinned playmodes.js, play.mjs, approach.js and
// reacts.mjs under public/bench). What this proves is the wiring in
// src/lib/play.svelte.ts: that makeHost hands those modules what they ask for,
// and that the same priority the stage uses (walk to a spot, then a play
// drive, then the stick, then the safe-area gate) gives the web's behaviour.
// The duck here is a point that moves exactly as commanded; MuJoCo is not run.
/* eslint-disable @typescript-eslint/no-explicit-any */
import { describe, expect, it, vi, beforeAll } from 'vitest';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

vi.mock('../src/lib/app.svelte', () => ({ app: {}, getStage: () => null }));
vi.mock('../src/lib/poses', () => ({ loadPoses: () => [] }));

const BENCH = join(__dirname, '../public/bench');
const load = (f: string) => import(/* @vite-ignore */ pathToFileURL(join(BENCH, f)).href);

let makePlay: any, planApproach: any, makeHost: any;
beforeAll(async () => {
  (globalThis as any).window = (globalThis as any).window ?? globalThis;
  ({ makePlay } = await load('playmodes.js'));
  ({ planApproach } = await load('approach.js'));
  ({ makeHost } = await import('../src/lib/play.svelte'));
}, 120_000);

const SPEED = { fwd: 0.25, back: -0.2, ang: 1 };

/** The slice of engine/stage.ts the host reads, on a duck that moves as commanded. */
function fakeStage() {
  const s: any = {
    p: { x: 0, y: 0, yaw: 0 }, stick: { vx: 0, vyaw: 0 }, playCmd: null, plan: null,
    goto_: { state: 'idle', note: '' }, effective: { vx: 0, vyaw: 0 }, gate: null as any, ball: null as any,
    pose: () => ({ ...s.p }), quat: () => [1, 0, 0, 0], height: () => 0.12,
    driveCommand: () => ({ ...s.effective }), speed: () => ({ ...SPEED }), doing: () => null,
    moves: () => [], fire: async () => true, play: async () => true,
    home: () => new Array(14).fill(0), names: () => [], ranges: () => ({ lo: [], hi: [] }),
    allNames: () => [], allHome: () => [], mjData: () => null, mjModel: () => null, duck: () => null,
    newData: () => null, forward: () => {},
    goto(x: number, y: number, yaw: number, tol = { pos: 0.03, yaw: 0.14 }) {
      s.plan = planApproach({ x, y, yaw }, tol, SPEED, tol.yaw >= Math.PI ? { direct: true } : {});
      s.goto_ = { state: 'running', note: '' }; return true;
    },
    stopGoto() { s.plan = null; if (s.goto_.state === 'running') s.goto_ = { state: 'idle', note: '' }; },
    gotoState: () => ({ ...s.goto_ }),
    setDrive(c: any) { s.playCmd = c; },
    placeBall(x: number, y: number) { s.ball = [x, y]; return true; },
    ballPos: () => s.ball,
    /** One 50 Hz control tick, in the stage's order. */
    tick(dt = 0.02) {
      let c = { ...s.stick };
      if (s.plan) {
        const r = s.plan.step(s.pose());
        if (r.failed) { s.plan = null; s.goto_ = { state: 'failed', note: r.note }; c = { vx: 0, vyaw: 0 }; }
        else if (r.done) { s.plan = null; s.goto_ = { state: 'idle', note: 'done' }; c = { vx: 0, vyaw: 0 }; }
        else c = { vx: r.vx, vyaw: r.vyaw };
      } else if (s.playCmd) c = { ...s.playCmd };
      if (s.gate) c = s.gate(c);
      s.effective = c;
      s.p.yaw += c.vyaw * dt;
      s.p.x += Math.cos(s.p.yaw) * c.vx * dt; s.p.y += Math.sin(s.p.yaw) * c.vx * dt;
    },
  };
  return s;
}

function setup() {
  const s = fakeStage(), captions: string[] = [];
  const host = makeHost(s, { ask: async () => '' }, (t: string) => captions.push(t), () => {});
  const play = makePlay(host);
  s.gate = (c: any) => play.gate(c);
  let now = 0;
  const run = (seconds: number) => {
    for (let i = 0; i < seconds * 50; i++) { s.tick(); now += 20; play.update(now); }
  };
  return { s, play, captions, run, now: () => now };
}

describe('play modes through the desktop host', () => {
  it('sends the duck to a clicked spot and says when it got there', async () => {
    const { play, captions, run } = setup();
    play.setMode('spot');
    await play.doAt([0.5, 0]);
    expect(captions.some(c => /Walking to the spot, 50 cm away/.test(c))).toBe(true);
    run(10);
    expect(captions).toContain('Reached the spot.');
  });

  it('stops the duck at the edge of a closed safe area, and says so', async () => {
    const { s, play, captions, run } = setup();
    play.setMode('safe');
    for (const p of [[-0.3, -0.3], [0.3, -0.3], [0.3, 0.3], [-0.3, 0.3]]) await play.doAt(p);
    await play.confirm();
    expect(captions.some(c => /Safe area closed, 4 corners/.test(c))).toBe(true);
    s.stick = { vx: 0.25, vyaw: 0 };
    run(4);
    expect(s.p.x).toBeLessThan(0.3);
    expect(s.p.x).toBeGreaterThan(0.1);
    expect(captions).toContain('Stopped at the edge of the safe area. Turn to go another way.');
    // Turning is still allowed at the edge.
    s.stick = { vx: 0, vyaw: 1 };
    run(0.5);
    expect(s.p.yaw).toBeGreaterThan(0.4);
  });

  it('times a lap round a three-gate track', async () => {
    const { s, play, captions, run } = setup();
    play.setMode('race');
    for (const p of [[0, 0], [1, 0], [1, 1]]) await play.doAt(p);
    await play.confirm();
    run(0.1);
    expect(captions.some(c => /clock is running/.test(c))).toBe(true);
    s.p = { x: 1, y: 0, yaw: 0 }; run(0.1);
    s.p = { x: 1, y: 1, yaw: 0 }; run(0.1);
    s.p = { x: 0, y: 0, yaw: 0 }; run(0.1);
    expect(captions.some(c => /^Lap 1: \d+\.\d s, best so far/.test(c))).toBe(true);
  });

  it('the laser pointer drives the duck toward the dot through setDrive', async () => {
    const { s, play, run } = setup();
    play.setMode('laser');
    await play.doAt([0.6, 0]);
    run(1);
    expect(s.p.x).toBeGreaterThan(0.1);
  });

  it('a plan is shown first and only runs on Go', async () => {
    const { s, play, captions, run } = setup();
    play.setMode('plan');
    await play.doAt([0.4, 0]);
    expect(play.confirmLabel()).toBe('Go');
    run(1);
    expect(s.p.x).toBe(0);
    await play.confirm();
    expect(captions).toContain('Go: the duck is walking the plan.');
    run(10);
    expect(captions).toContain('Reached the spot.');
  });

  it('a neutral sentence gets no reaction, and says so', async () => {
    const { play, captions } = setup();
    play.setMode('talk');
    await play.hear('the table is brown');
    expect(captions).toContain('Nothing to react to in that. Your duck stays as it is.');
    expect(play.reacting).toBe(null);
  });
});
