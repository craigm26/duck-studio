// App-wide state: which screen, the practice duck's status, the pose library.
import { Stage, type StageStatus } from '../engine/stage';
import { loadPoses, savePoses, type DuckPose, type Robot } from './poses';

export type Tab = 'play' | 'moves' | 'studio';
export type StudioPage = 'poses' | 'motions' | 'chat' | 'settings' | null;
export type Appearance = 'light' | 'system' | 'dark';

export interface SavedMotion {
  id: string;
  name: string;
  /** Pose ids, in order. */
  poses: string[];
  move: number;
  hold: number;
  /** Keyframes, for motions drafted in the chat (not built from saved poses). */
  frames?: { t: number; pose: number[] }[];
  madeAt: number;
}

const APPEARANCE = 'studio.appearance.v1';
const MOTIONS = 'studio.motions.v1';

function read<T>(key: string, fallback: T): T {
  try { const v = localStorage.getItem(key); return v ? JSON.parse(v) as T : fallback; } catch { return fallback; }
}
function write(key: string, v: unknown) { try { localStorage.setItem(key, JSON.stringify(v)); } catch { /* private window */ } }

export const app = $state({
  tab: 'play' as Tab,
  studio: null as StudioPage,
  appearance: read<Appearance>(APPEARANCE, 'light'),
  status: { activity: 'loading', note: 'Loading the physics…', moveId: null, speed: 0, height: 0,
            upright: true, variant: 'legs', ticks: 0 } as StageStatus,
  poses: loadPoses() as DuckPose[],
  motions: read<SavedMotion[]>(MOTIONS, []),
  /** A short message at the bottom of the stage: what just happened, in words. */
  toast: '',
  /** The pose being edited (14 radians) while posing, else null. */
  posing: null as number[] | null,
  selectedJoint: 2,
  robot: null as Robot | null,
});

let stage: Stage | null = null;
export const getStage = () => stage;

export async function bootStage(canvas: HTMLCanvasElement) {
  if (stage) return stage;
  stage = await Stage.create(canvas, './bench/');
  stage.colours = stageColours;
  stage.scenePaint = scenePaint;
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => stage?.repaint());
  (window as unknown as { __duckStage: Stage }).__duckStage = stage;
  stage.onStatus(s => {
    app.status = s;
    if (!app.robot && s.activity !== 'loading' && s.activity !== 'error' && stage) {
      app.robot = {
        names: stage.names(), home: stage.home(), ...stage.ranges(),
        allNames: stage.allNames(), allHome: stage.allHome(),
      };
    }
  });
  return stage;
}

function hexToRgb(v: string): [number, number, number] | null {
  const m = /^#([0-9a-f]{6})$/i.exec(v.trim());
  if (!m) return null;
  const n = parseInt(m[1], 16);
  return [(n >> 16 & 255) / 255, (n >> 8 & 255) / 255, (n & 255) / 255];
}

/** The playmat, read from the palette's stage tokens so dark mode follows. */
function stageColours() {
  const css = getComputedStyle(document.documentElement);
  return {
    bg: hexToRgb(css.getPropertyValue('--stage-deck')) ?? [0.66, 0.86, 0.85],
    grid: hexToRgb(css.getPropertyValue('--stage-grid-major')) ?? [0.43, 0.73, 0.71],
  };
}

/**
 * The bench scene in the app's stage tokens (docs/design/playful-theme.md, "3D
 * practice floor"): lavender walls, cream steps and blocks, an orange ball.
 * Nothing red: red is Stop.
 */
function scenePaint(): [RegExp, [number, number, number]][] {
  const css = getComputedStyle(document.documentElement);
  const tok = (name: string, fb: [number, number, number]) => hexToRgb(css.getPropertyValue(name)) ?? fb;
  return [
    [/^wall_/, tok('--stage-wall', [0.71, 0.58, 0.77])],
    [/^step\d+_geom$/, tok('--stage-prop', [0.98, 0.94, 0.87])],
    [/^block_/, tok('--stage-prop', [0.98, 0.94, 0.87])],
    [/^ball_geom$/, tok('--action-primary', [1, 0.48, 0.1])],
    [/^cone_/, tok('--action-yellow', [1, 0.76, 0.16])],
  ];
}

export function setAppearance(a: Appearance) {
  app.appearance = a;
  document.documentElement.dataset.appearance = a;
  requestAnimationFrame(() => stage?.repaint());
  write(APPEARANCE, a);
}

export function persistPoses() {
  if (!savePoses(app.poses)) say('This computer would not save the poses. Export them as files to keep them.');
}
export function persistMotions() { write(MOTIONS, app.motions); }

let toastTimer: ReturnType<typeof setTimeout> | undefined;
export function say(text: string, ms = 5000) {
  app.toast = text;
  clearTimeout(toastTimer);
  if (text) toastTimer = setTimeout(() => { app.toast = ''; }, ms);
}

export function go(tab: Tab, page: StudioPage = null) {
  app.tab = tab;
  app.studio = tab === 'studio' ? page : null;
  if (stage?.isPosing() && !(tab === 'studio' && page === 'poses')) stopPosing();
}

// ── posing, with undo ──
const undoStack: number[][] = [];
const redoStack: number[][] = [];
export const history = $state({ undo: 0, redo: 0 });
const syncHistory = () => { history.undo = undoStack.length; history.redo = redoStack.length; };

export async function startPosing(q?: number[]) {
  const s = getStage();
  if (!s?.ready) return false;
  if (s.busy) { say('Wait for the duck to finish its move.', 2500); return false; }
  undoStack.length = 0; redoStack.length = 0; syncHistory();
  await s.startPosing(q);
  app.posing = (q ?? s.home()).slice();
  return true;
}
export function setPose(q: number[], remember = true) {
  if (!app.posing) return;
  if (remember) { undoStack.push(app.posing.slice()); if (undoStack.length > 200) undoStack.shift(); redoStack.length = 0; syncHistory(); }
  const r = app.robot!;
  const clamped = q.map((v, k) => Math.min(Math.max(v, r.lo[k]), r.hi[k]));
  app.posing = clamped;
  getStage()?.setPose(clamped);
}
/** Call once before a drag so the whole drag is one undo step. */
export function rememberPose() {
  if (!app.posing) return;
  undoStack.push(app.posing.slice()); redoStack.length = 0; syncHistory();
}
export function setJoint(k: number, rad: number, remember = true) {
  if (!app.posing) return;
  const q = app.posing.slice(); q[k] = rad; setPose(q, remember);
}
export function undoPose() {
  const q = undoStack.pop(); if (!q || !app.posing) return;
  redoStack.push(app.posing.slice()); syncHistory(); setPose(q, false);
}
export function redoPose() {
  const q = redoStack.pop(); if (!q || !app.posing) return;
  undoStack.push(app.posing.slice()); syncHistory(); setPose(q, false);
}
export function stopPosing() { getStage()?.stopPosing(); app.posing = null; }

export function stopDuck() {
  if (app.posing) stopPosing();
  getStage()?.stop();
}
