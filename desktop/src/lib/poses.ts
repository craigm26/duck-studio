// The pose library: duck-pose/1 files and motions made from them.
//
// THE FILES ARE THE CONTRACT WITH THE iPHONE APP. A pose kept here opens there
// and back: StudioKit's BrowserFilesTests decode Fixtures/desktop/browser.duckpose
// and browser.duckintent, which were written by this exact shape. Change a field
// here and that test is the one that has to change with it.

import { invoke, isTauri } from '@tauri-apps/api/core';

export const POSE_FORMAT = 'duck-pose/1';
export const INTENT_FORMAT = 'duck-intent/2';
const DEG = 180 / Math.PI;
const STORE = 'studio.poses.v1';

export interface Robot {
  names: string[]; home: number[]; lo: number[]; hi: number[];
  allNames: string[]; allHome: number[];
}

export interface DuckPose {
  format: typeof POSE_FORMAT;
  id: string;
  name: string;
  about: string;
  units: 'radians';
  angles: Record<string, number>;
  madeAt: number;
  source: { kind: string; how?: string };
}

export interface Keyframe { t: number; pose: number[] }

/**
 * Plain names, the same words AND ORDER as the iPhone's
 * MotionProposal.jointVocabulary (duckbench chat.mjs VOCAB). The order matters:
 * DuckPose.summary lists moved joints in it, and so does this.
 */
export const VOCAB: [string, string][] = [
  ['neck', 'neck_pitch'], ['head nod', 'head_pitch'], ['head turn', 'head_yaw'],
  ['head tilt', 'head_roll'], ['beak', 'mouth'],
  ['left hip swing', 'left_hip_yaw'], ['left hip lean', 'left_hip_roll'],
  ['left hip', 'left_hip_pitch'], ['left knee', 'left_knee'], ['left ankle', 'left_ankle'],
  ['right hip swing', 'right_hip_yaw'], ['right hip lean', 'right_hip_roll'],
  ['right hip', 'right_hip_pitch'], ['right knee', 'right_knee'], ['right ankle', 'right_ankle'],
];
export const WORDS: Record<string, string> = Object.fromEntries(VOCAB.map(([w, n]) => [n, w]));

export const word = (name: string) => WORDS[name] ?? name.replace(/_/g, ' ');
export const degrees = (rad: number) => rad * DEG;

const uuid = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now() + Math.random())).toUpperCase();

export function clamp(r: Robot, v: number, k: number) { return Math.min(Math.max(v, r.lo[k]), r.hi[k]); }

export function toFile(r: Robot, name: string, about: string, q14: number[],
                       source: DuckPose['source'] = { kind: 'posed' }, id: string | null = null): DuckPose {
  const angles: Record<string, number> = {};
  r.allNames.forEach((n, i) => { angles[n] = r.allHome[i]; });
  r.names.forEach((n, k) => { angles[n] = q14[k]; });
  return { format: POSE_FORMAT, id: id || uuid(), name, about, units: 'radians', angles,
           madeAt: Date.now() / 1000, source };
}

export function fromFile(r: Robot, p: DuckPose): number[] {
  return r.names.map((n, k) => clamp(r, typeof p.angles[n] === 'number' ? p.angles[n] : r.home[k], k));
}

export function readPose(r: Robot, text: string): DuckPose {
  const p = JSON.parse(text);
  if (!p || p.format !== POSE_FORMAT) throw new Error('This is not a duck-pose/1 file.');
  if (typeof p.name !== 'string' || typeof p.angles !== 'object') throw new Error('The file has no name or angles.');
  const known = new Set(r.allNames);
  for (const n of Object.keys(p.angles)) if (!known.has(n)) throw new Error(`"${n}" is not a joint this robot has.`);
  return { ...p, id: p.id || uuid(), about: p.about || '' };
}

const norm = (s: string) => s.toLowerCase().replace(/[_-]/g, ' ').replace(/\s+/g, ' ').trim();

export function uniqueName(poses: DuckPose[], base: string, exceptId: string | null = null) {
  const root = base.trim() || 'Pose';
  const taken = new Set(poses.filter(p => p.id !== exceptId).map(p => norm(p.name)));
  if (!taken.has(norm(root))) return root;
  let n = 2;
  while (taken.has(norm(`${root} ${n}`))) n++;
  return `${root} ${n}`;
}

/** Left and right swapped; yaw and roll of the head flipped. */
export function mirrored(r: Robot, src: number[]) {
  const out = src.slice();
  for (let i = 0; i < 5; i++) { out[i] = -src[9 + i]; out[9 + i] = -src[i]; }
  out[7] = -src[7]; out[8] = -src[8];
  return out.map((v, k) => clamp(r, v, k));
}

export function summary(r: Robot, q14: number[]) {
  const moved = VOCAB.map(([w, n]) => {
    const k = r.names.indexOf(n);
    return [w, k < 0 ? 0 : Math.round((q14[k] - r.home[k]) * DEG)] as const;
  }).filter(([, d]) => Math.abs(d) >= 2).map(([w, d]) => `${w} ${d > 0 ? '+' : ''}${d}°`);
  return moved.length ? moved.join(', ') : 'standing';
}

/** Standing, through each pose in order, back to standing: PoseLibrary.motion's shape. */
export function motionTrack(r: Robot, poses: DuckPose[], ids: string[], move = 0.8, hold = 0): Keyframe[] {
  const frames: Keyframe[] = [];
  let t = 0;
  move = Math.max(move || 0.8, 0.2);
  hold = Math.max(hold || 0, 0);
  for (const id of ids) {
    const p = poses.find(x => x.id === id);
    if (!p) continue;
    const pose = fromFile(r, p);
    t += move; frames.push({ t, pose });
    if (hold > 0.01) { t += hold; frames.push({ t, pose }); }
  }
  t += 0.6; frames.push({ t, pose: r.home.slice() });
  return frames;
}

/** duckbench intent.mjs poseAt: smoothstep between keyframes, from home at t=0. */
export function poseAt(track: Keyframe[], time: number, home: number[]) {
  if (time <= 0) return home.slice();
  let prevT = 0, prevPose = home;
  for (const f of track) {
    if (time <= f.t) {
      const u = (time - prevT) / Math.max(f.t - prevT, 1e-6);
      const s = u * u * (3 - 2 * u);
      return f.pose.map((v, k) => prevPose[k] + (v - prevPose[k]) * s);
    }
    prevT = f.t; prevPose = f.pose;
  }
  return track[track.length - 1].pose.slice();
}

/** A duck-intent/2 file: 50 Hz frames, starts and ends standing, rides the stand policy. */
export function intentFile(r: Robot, frames: Keyframe[], name: string, note: string) {
  const end = frames[frames.length - 1].t;
  const hz = 50;
  const out: number[][] = [];
  for (let i = 0; i <= Math.round(end * hz); i++) out.push(poseAt(frames, i / hz, r.home).map(v => +v.toFixed(5)));
  return {
    format: INTENT_FORMAT, name, hz, frames: out,
    netYaw: 0, loops: false, startsFrom: 'standing', endsIn: 'standing',
    policy: 'BEST_alpha_stand.onnx', authored: true, note,
  };
}

export function loadPoses(): DuckPose[] {
  try { return JSON.parse(localStorage.getItem(STORE) || '[]').filter((p: DuckPose) => p && p.format === POSE_FORMAT); }
  catch { return []; }
}

export function savePoses(poses: DuckPose[]): boolean {
  try { localStorage.setItem(STORE, JSON.stringify(poses)); return true; } catch { return false; }
}

/**
 * Save a file where the person chooses. In the desktop app that is the system
 * save dialog (src-tauri save_file); in a browser it is a download.
 * Resolves to a short sentence about what happened, or '' if cancelled.
 */
export async function download(filename: string, obj: unknown): Promise<string> {
  const name = filename.replace(/[/\\:\u0000]/g, '-');
  const text = JSON.stringify(obj, null, 2);
  if (isTauri()) {
    const path = await invoke<string | null>('save_file', { name, contents: text });
    return path ? `Saved ${path}` : '';
  }
  const blob = new Blob([text], { type: 'application/json' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = name;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  return `Downloaded ${name}`;
}
