// The practice duck: MuJoCo physics + the trained policies, with no page in it.
//
// A PORT OF THE CORE OF duckbench site/sim.js, not a rewrite. The control loop
// (observation, action, low-pass) is NOT here: it is duckbench's duckloop.mjs,
// imported from the vendored, digest-pinned copy under /bench. What lives here
// is the part sim.js welded to its own page: which policy is driving, the
// tick, posing, and playing keyframes as an offset on the standing policy.
//
// The rules carried over, because each one was learned by a duck falling over:
//   - An intent is an OFFSET on a policy, never a replacement (kp 0.55 servos
//     cannot hold a pose against gravity).
//   - Stairs are re-asserted every tick even when flat, or they drift.
//   - Joints are found by NAME, never by qpos index.
//   - Modes (sit, stand, hold) replace each other; one-shots are exclusive.

/* eslint-disable @typescript-eslint/no-explicit-any */

export type Variant = 'legs' | 'rollers';
export type Activity = 'loading' | 'driving' | 'mode' | 'move' | 'motion' | 'posing' | 'error';

export interface Move {
  id: string;
  label: string;
  key: string;
  kind: 'oneshot' | 'phase' | 'until' | 'mode' | 'track';
  about: string;
}

export interface StageStatus {
  activity: Activity;
  /** One plain sentence, or '' when there is nothing to say. */
  note: string;
  moveId: string | null;
  speed: number;
  height: number;
  upright: boolean;
  variant: Variant;
  ticks: number;
}

export interface Keyframe { t: number; pose: number[] }

export interface StageColours { bg: [number, number, number]; grid: [number, number, number] }

/** A drive command in the runtime's own units: m/s forward, rad/s of yaw. */
export interface DriveCmd { vx: number; vyaw: number }
export interface GotoState { state: 'idle' | 'running' | 'failed'; note: string }
/** What the play modes draw over a frame: floor marks and a see-through duck. */
export interface Overlay { marks: unknown[] | null; ghost: unknown | null }

// The arrival tolerance duckbench's sequences use for a walk to a pose
// (site/intent-specs.js TOL). Not vendored: that file carries the staging rules
// for the climbing moves, which this app does not run.
const GOTO_TOL = { pos: 0.030, yaw: 0.14 };

const DECIMATION = 4;

const TRACK_MOVES: Move[] = [
  { id: 'back_roll', label: 'Back roll', key: 'b', kind: 'track', about: 'A keyframed roll over the standing policy.' },
];

const ABOUT: Record<string, string> = {
  kick_left: 'Pollen’s left kick policy, half a second.',
  kick_right: 'Pollen’s right kick policy, half a second.',
  ground_pick: 'Bends down to the floor and back up.',
  roulade: 'A forward roll. Done when it is upright again.',
  sit: 'Sits down and stays down until you ask for something else.',
  stand: 'Stands back up, then hands back to walking.',
  hold: 'Holds still on the standing policy.',
};

export class Stage {
  private mj: any; private ort: any; private model: any; private data: any;
  private renderer: any = null; private session: any = null; private inputName = '';
  private C: any; private HOME: number[] = []; private LO: number[] = []; private HI: number[] = [];
  private buildObs: any; private projectedGravity: any; private command: any; private findDuckJoints: any;
  private DUCK: any = null; private STAIRS: any = null; private GYRO = 0; private GEOM_TYPES: any = null;
  private stairs: any; private poseAt: any; private intents: any[] = []; private speedsOf: any;
  private lastAction = new Array(14).fill(0);
  private ticks = 0;
  private cmd = { vx: 0, vy: 0, vyaw: 0 };
  private skill: any = null; private mode: any = null; private intent: any = null; private lockUntil = 0;
  private posing: { base: number[]; q: number[] } | null = null;
  private sessions = new Map<string, any>();
  private tracks: Record<string, any> = {};
  private switching = true;
  private variant: Variant = 'legs';
  private driveSpeed = { fwd: 0.25, back: -0.2, ang: 1 };
  private jointIdCache: number[] | null = null;
  private raf = 0; private acc = 0; private last = 0; private stepping = false;
  // The play modes (duckbench site/playmodes.js) drive through these. A walk to
  // a spot outranks a play drive (the laser), which outranks the person's
  // stick; the safe area, `gate`, has the last word over all of them, the same
  // order duckbench's sim.js reads its controls in.
  private planApproach: any = null;
  private gotoPlan: any = null;
  private gotoInfo: GotoState = { state: 'idle', note: '' };
  private playCmd: DriveCmd | null = null;
  private effective: DriveCmd = { vx: 0, vyaw: 0 };
  private ballCache: { model: any; at: { q: number; v: number; r: number } | null } | null = null;
  /** The safe area, applied to the final drive command every control tick. */
  gate: ((c: DriveCmd) => DriveCmd) | null = null;
  /** Called once per drawn frame for the play modes' marks and ghost. */
  overlay: ((now: number) => Overlay) | null = null;
  private note = 'Loading the physics…';
  private failed = false;
  private listeners = new Set<(s: StageStatus) => void>();
  zoom = 0.72;
  colours: () => StageColours = () => ({ bg: [0.66, 0.86, 0.85], grid: [0.43, 0.73, 0.71] });
  /**
   * Colours for the scene's own props, by geom-name pattern. The vendored scene
   * is the bench's (grey walls, a red block); the stage repaints it in the app's
   * tokens at load, in memory only, so the pinned files stay byte-identical.
   */
  scenePaint: () => [RegExp, [number, number, number]][] = () => [];

  private constructor(private canvas: HTMLCanvasElement, private base: string) {}

  /** Load MuJoCo, the scene and the drive policy, then start the 50 Hz loop. */
  static async create(canvas: HTMLCanvasElement, base = '/bench/'): Promise<Stage> {
    // TAKE THE CONTEXT FIRST, NOT PREMULTIPLIED. render.js clears to (bg, alpha 0)
    // and asks for a default context; under premultiplied alpha that clear is an
    // invalid colour and composites as near-white. The first getContext call
    // fixes the attributes, so asking here first makes the clear truly
    // transparent and the stage's own playmat shows through.
    canvas.getContext('webgl', { antialias: true, alpha: true, premultipliedAlpha: false });
    const s = new Stage(canvas, base);
    s.start();
    return s;
  }

  private url(name: string) { return new URL(name, new URL(this.base, document.baseURI)).href; }
  private async importBench(name: string): Promise<any> { return import(/* @vite-ignore */ this.url(name)); }

  private async start() {
    try {
      const [{ default: loadMuJoCo }, ort, loop, render, stairs, intents, intentMjs, approach] = await Promise.all([
        this.importBench('vendor/mujoco.js'),
        this.importBench('vendor/ort/ort.wasm.min.mjs'),
        this.importBench('duckloop.mjs'),
        this.importBench('render.js'),
        this.importBench('stairs.js'),
        this.importBench('intents.js'),
        this.importBench('intent.mjs'),
        this.importBench('approach.js'),
      ]);
      this.planApproach = approach.planApproach;
      this.poseAt = intentMjs.poseAt;
      this.ort = ort;
      // onnxruntime resolves wasmPaths against ITS OWN module URL; absolute or nothing.
      ort.env.wasm.wasmPaths = this.url('vendor/ort/');
      ort.env.wasm.numThreads = 1;
      this.stairs = stairs;
      this.intents = intents.INTENTS;
      this.speedsOf = intents.speeds;
      (this as any).createRenderer = render.createRenderer;
      this.C = await (await fetch(this.url('duckkit-constants.json'))).json();
      const L = loop.makeLoop(this.C);
      Object.assign(this, {
        HOME: L.HOME, LO: L.LO, HI: L.HI, buildObs: L.buildObs,
        projectedGravity: L.projectedGravity, command: L.command, findDuckJoints: L.findDuckJoints,
      });
      this.mj = await loadMuJoCo();
      await this.loadVariant('legs');
      for (const [id, file] of [['back_roll', 'intent-backroll.json']]) {
        try { this.tracks[id] = await (await fetch(this.url(file))).json(); } catch { /* optional */ }
      }
      this.note = '';
      this.emit();
      this.last = performance.now();
      this.raf = requestAnimationFrame(this.frame);
    } catch (err: any) {
      this.failed = true;
      this.note = 'The practice duck could not start: ' + (err?.message || err);
      this.emit();
      console.error(err);
    }
  }

  async loadVariant(name: Variant) {
    this.switching = true;
    this.note = name === 'legs' ? 'Loading the duck…' : 'Putting the skates on…';
    this.emit();
    const files = name === 'legs'
      ? { mjb: 'scene.mjb', visual: 'duck-visual.bin', drive: 'alpha_walking.onnx' }
      : { mjb: 'scene-rollers.mjb', visual: 'duck-visual-rollers.bin', drive: 'BEST_roller.onnx' };
    const mj = this.mj;
    const buf = await (await fetch(this.url(files.mjb))).arrayBuffer();
    mj.FS.writeFile('/' + files.mjb, new Uint8Array(buf));
    this.model = mj.MjModel.mj_loadBinary('/' + files.mjb, new mj.MjVFS());
    this.data = new mj.MjData(this.model);
    this.GEOM_TYPES = {
      plane: mj.mjtGeom.mjGEOM_PLANE.value, sphere: mj.mjtGeom.mjGEOM_SPHERE.value,
      capsule: mj.mjtGeom.mjGEOM_CAPSULE.value, box: mj.mjtGeom.mjGEOM_BOX.value,
      mesh: mj.mjtGeom.mjGEOM_MESH.value,
    };
    this.GYRO = 0;
    for (let i = 0; i < this.model.nsensor; i++) {
      if (this.model.sensor(i).name === 'imu_ang_vel') this.GYRO = this.model.sensor(i).adr;
    }
    this.DUCK = this.findDuckJoints(this.model);
    this.STAIRS = this.stairs.findStairJoints(this.model);
    this.jointIdCache = null;
    this.renderer = await (this as any).createRenderer(this.canvas, this.url(files.visual));
    this.session = await this.ort.InferenceSession.create(this.url(files.drive));
    this.inputName = this.session.inputNames[0];
    this.driveSpeed = this.speedsOf(name);
    this.variant = name;
    this.sessions.clear();
    this.posing = null;
    this.repaint();
    this.reset();
    this.note = '';
    this.switching = false;
    this.emit();
  }

  /** Apply `scenePaint` to the loaded model. Call again when the appearance changes. */
  repaint() {
    const m = this.model;
    if (!m) return;
    const rules = this.scenePaint();
    for (let g = 0; g < m.ngeom; g++) {
      const name = m.geom(g).name as string;
      const rule = rules.find(([re]) => re.test(name));
      if (!rule) continue;
      const [r, gg, b] = rule[1];
      m.geom_rgba[g * 4] = r; m.geom_rgba[g * 4 + 1] = gg; m.geom_rgba[g * 4 + 2] = b;
    }
  }

  // ── what the UI reads ──────────────────────────────────────────────────

  onStatus(fn: (s: StageStatus) => void) { this.listeners.add(fn); fn(this.status()); return () => this.listeners.delete(fn); }

  status(): StageStatus {
    const ready = !!this.DUCK && !!this.data;
    const f = ready ? this.DUCK.freeQpos : 0, fd = ready ? this.DUCK.freeDof : 0;
    const q = ready ? [this.data.qpos[f+3], this.data.qpos[f+4], this.data.qpos[f+5], this.data.qpos[f+6]] : [1, 0, 0, 0];
    const activity: Activity = this.failed ? 'error'
      : (this.switching || !ready) ? 'loading'
      : this.posing ? 'posing'
      : this.intent?.id === 'studio' ? 'motion'
      : (this.skill || this.intent) ? 'move'
      : this.mode ? 'mode' : 'driving';
    return {
      activity,
      note: this.note,
      moveId: this.skill?.intent.id ?? this.intent?.id ?? this.mode?.intent.id ?? null,
      speed: ready ? Math.hypot(this.data.qvel[fd], this.data.qvel[fd + 1]) : 0,
      height: ready ? this.data.qpos[f + 2] : 0,
      upright: ready ? this.projectedGravity(q)[2] < -0.85 : true,
      variant: this.variant,
      ticks: this.ticks,
    };
  }

  moves(): Move[] {
    const own: Move[] = this.intents.map((i: any) => ({
      id: i.id, label: i.label, key: i.key, kind: i.kind, about: ABOUT[i.id] ?? '',
    }));
    return [...own, ...TRACK_MOVES.filter(m => this.tracks[m.id])];
  }

  get ready() { return !this.switching && !!this.data && !this.failed; }
  get busy() { return this.skill !== null || this.intent !== null || this.ticks < this.lockUntil; }

  // ── what the UI does ───────────────────────────────────────────────────

  /** -1..1 forward and turn, scaled to the runtime's own speeds. */
  drive(fwd: number, turn: number) {
    this.cmd.vx = fwd > 0 ? fwd * this.driveSpeed.fwd : fwd < 0 ? -fwd * this.driveSpeed.back : 0;
    this.cmd.vyaw = turn * this.driveSpeed.ang;
  }

  /** Stop: zero the command and drop any move. The duck settles under its policy. */
  stop() {
    this.cmd = { vx: 0, vy: 0, vyaw: 0 };
    this.stopGoto(); this.playCmd = null;
    this.skill = null; this.intent = null; this.mode = null;
    this.note = '';
    this.emit();
  }

  /** Put the duck back on its feet at the origin. A real robot cannot do this. */
  reset() {
    const { mj, model, data, DUCK, HOME } = this;
    mj.mj_resetData(model, data);
    data.qpos[DUCK.freeQpos + 2] = 0.12; data.qpos[DUCK.freeQpos + 3] = 1;
    for (let i = 0; i < 14; i++) { data.qpos[DUCK.qpos[i]] = HOME[i]; data.ctrl[i] = HOME[i]; }
    this.applyStairs();
    mj.mj_forward(model, data);
    this.lastAction = new Array(14).fill(0); this.ticks = 0;
    this.skill = null; this.intent = null; this.mode = null; this.lockUntil = 0;
    // A walk in progress cannot survive the duck being put back at the start;
    // it ends as a failure with the reason, so the play modes caption it.
    if (this.gotoInfo.state === 'running') this.gotoInfo = { state: 'failed', note: 'the duck was put back at the start' };
    this.gotoPlan = null; this.playCmd = null; this.effective = { vx: 0, vyaw: 0 };
    this.emit();
  }

  /** Play a move by id. Resolves false when the duck is busy or it could not load. */
  async fire(id: string): Promise<boolean> {
    if (!this.ready || this.posing) return false;
    const item = this.intents.find((i: any) => i.id === id);
    if (this.busy && item?.kind !== 'mode') return false;
    if (item?.kind === 'mode') {
      const s = await this.policy(item.policy);
      if (!s) return false;
      this.mode = { intent: item, session: s, t0: this.ticks };
    } else if (item) {
      const s = await this.policy(item.policy);
      if (!s) return false;
      this.skill = { intent: item, session: s, t0: this.ticks };
    } else if (this.tracks[id]) {
      const t = this.tracks[id];
      const s = await this.policy(t.policy);
      if (!s) return false;
      this.mode = null;
      this.intent = { id, track: t.keyframes, blend: t.blend, session: s, t0: this.ticks,
                      params: { approach: t.approach || 0 }, tail: 1.2 };
    } else return false;
    this.emit();
    return true;
  }

  // ── posing and motions (the pose library) ─────────────────────────────

  names(): string[] { return this.C.jointNames.filter((n: string) => n !== 'mouth'); }
  home(): number[] { return this.HOME.slice(); }
  ranges() { return { lo: this.LO.slice(), hi: this.HI.slice() }; }
  /** The full joint list including the mouth, for duck-pose/1 files. */
  allNames(): string[] { return this.C.jointNames.slice(); }
  allHome(): number[] { return this.C.homePose.slice(); }
  isPosing() { return this.posing !== null; }

  /** Stand, settle 40 ticks on the stand policy, then hold `q` still. */
  async startPosing(q?: number[]) {
    if (!this.ready) return;
    this.posing = null;
    this.reset();
    this.mode = { intent: { id: 'hold', cmd: () => ({}) }, session: await this.policy('BEST_alpha_stand.onnx'), t0: 0 };
    await this.settle();
    this.mode = null;
    const f = this.DUCK.freeQpos;
    const base: number[] = [];
    for (let i = 0; i < 7; i++) base.push(this.data.qpos[f + i]);
    this.posing = { base, q: (q || this.HOME).slice() };
    this.holdPose();
    this.emit();
  }

  setPose(q: number[]) { if (this.posing) { this.posing.q = q.slice(); this.holdPose(); } }

  stopPosing() { if (!this.posing) return; this.posing = null; this.reset(); }

  /** Screen position (CSS px within the canvas) of each policy joint's anchor. */
  anchors(): ({ k: number; x: number; y: number } | null)[] {
    if (!this.renderer?.project || !this.data) return [];
    const ids = this.jointIds();
    const d = this.data;
    return ids.map((j, k) => {
      if (j < 0) return null;
      const at = this.renderer.project([d.xanchor[3*j], d.xanchor[3*j + 1], d.xanchor[3*j + 2]]);
      return at ? { k, ...at } : null;
    });
  }

  /** Play keyframes over the standing policy, as an offset. False if busy. */
  async play(track: Keyframe[], blend = 1): Promise<boolean> {
    if (!this.ready || this.busy) return false;
    this.posing = null;
    this.reset();
    const s = await this.policy('BEST_alpha_stand.onnx');
    this.mode = { intent: { id: 'hold', cmd: () => ({}) }, session: s, t0: 0 };
    await this.settle();
    this.mode = null;
    this.intent = { id: 'studio', track, blend, session: s || this.session, t0: this.ticks,
                    params: { approach: 0 }, tail: 0.8 };
    this.emit();
    return true;
  }

  /** Every primitive geom in the scene: name, type, colour. For checks and tuning. */
  geoms() {
    const m = this.model, out: { g: number; name: string; type: number; rgba: number[] }[] = [];
    if (!m) return out;
    for (let g = 0; g < m.ngeom; g++) {
      out.push({ g, name: m.geom(g).name, type: m.geom_type[g], rgba: Array.from(m.geom_rgba.slice(g * 4, g * 4 + 4) as Float32Array) });
    }
    return out;
  }

  // ── what the play modes need (the `host` of duckbench site/playmodes.js) ──

  pose() {
    const d = this.data, f = this.DUCK?.freeQpos ?? 0;
    if (!d) return { x: 0, y: 0, yaw: 0 };
    const [w, x, y, z] = [d.qpos[f+3], d.qpos[f+4], d.qpos[f+5], d.qpos[f+6]];
    return { x: d.qpos[f], y: d.qpos[f+1], yaw: Math.atan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z)) };
  }
  quat(): number[] { const d = this.data, f = this.DUCK.freeQpos; return [d.qpos[f+3], d.qpos[f+4], d.qpos[f+5], d.qpos[f+6]]; }
  height(): number { return this.data ? this.data.qpos[this.DUCK.freeQpos + 2] : 0; }
  /** The command the duck is actually walking on, after every override and the gate. */
  driveCommand(): DriveCmd { return { ...this.effective }; }
  speed() { return { ...this.driveSpeed }; }
  /** The move or motion in progress, in words, or null. */
  doing(): string | null {
    if (this.intent) return this.intent.id === 'studio' ? 'a Studio motion' : (this.moves().find(m => m.id === this.intent.id)?.label ?? this.intent.id);
    if (this.skill) return this.skill.intent.label ?? this.skill.intent.id;
    return null;
  }
  mjModel() { return this.model; }
  mjData() { return this.data; }
  duck() { return this.DUCK; }
  newData() { return new this.mj.MjData(this.model); }
  forward(d: any) { this.mj.mj_forward(this.model, d); }

  /** Walk to a floor pose with duckbench's approach controller. */
  goto(x: number, y: number, yaw: number, tol: { pos: number; yaw: number } = GOTO_TOL) {
    if (!this.planApproach || !this.ready) return false;
    this.gotoPlan = this.planApproach({ x, y, yaw }, tol, this.driveSpeed, tol.yaw >= Math.PI ? { direct: true } : {});
    this.gotoInfo = { state: 'running', note: '' };
    return true;
  }
  stopGoto() { if (this.gotoInfo.state === 'running') this.gotoInfo = { state: 'idle', note: '' }; this.gotoPlan = null; }
  gotoState(): GotoState { return { ...this.gotoInfo }; }
  /** A drive from a play mode (the laser pointer), or null to hand back. */
  setDrive(c: DriveCmd | null) { this.playCmd = c ? { ...c } : null; }

  private ball() {
    const m = this.model;
    if (!m) return null;
    if (this.ballCache?.model === m) return this.ballCache!.at;
    let at: { q: number; v: number; r: number } | null = null;
    for (let j = 0; j < m.njnt; j++) {
      if (m.jnt(j).name !== 'ball_free') continue;
      const body = m.jnt_bodyid[j];
      let r = 0.03;
      for (let g = 0; g < m.ngeom; g++) if (m.geom_bodyid[g] === body) { r = m.geom_size[g * 3]; break; }
      at = { q: m.jnt_qposadr[j], v: m.jnt_dofadr[j], r };
    }
    this.ballCache = { model: m, at };
    return at;
  }
  /** Put the scene's ball on the floor at (x, y). False when the scene has none. */
  placeBall(x: number, y: number) {
    const b = this.ball(), d = this.data;
    if (!b || !d) return false;
    d.qpos[b.q] = x; d.qpos[b.q + 1] = y; d.qpos[b.q + 2] = b.r + 0.002;
    d.qpos[b.q + 3] = 1; d.qpos[b.q + 4] = 0; d.qpos[b.q + 5] = 0; d.qpos[b.q + 6] = 0;
    for (let i = 0; i < 6; i++) d.qvel[b.v + i] = 0;
    this.mj.mj_forward(this.model, d);
    return true;
  }
  ballPos(): [number, number] | null {
    const b = this.ball(), d = this.data;
    if (!b || !d || d.qpos[b.q + 2] < -0.5) return null;
    return [d.qpos[b.q], d.qpos[b.q + 1]];
  }
  /** Canvas CSS px to a floor point [x, y], from the last frame drawn. */
  floorAt(px: number, py: number): [number, number] | null {
    return this.renderer?.floorAt ? this.renderer.floorAt(px, py) : null;
  }

  destroy() { cancelAnimationFrame(this.raf); this.listeners.clear(); }

  // ── inside ─────────────────────────────────────────────────────────────

  private emit() { const s = this.status(); for (const fn of this.listeners) fn(s); }

  private async policy(file: string) {
    let s = this.sessions.get(file);
    if (s) return s;
    this.note = 'Loading the move…'; this.emit();
    try {
      s = await this.ort.InferenceSession.create(this.url(file));
      this.sessions.set(file, s);
      this.note = '';
      return s;
    } catch (err: any) {
      this.note = 'That move could not be loaded: ' + (err?.message || err);
      return null;
    } finally { this.emit(); }
  }

  private applyStairs() {
    if (this.STAIRS) this.stairs.clearStairs(this.data, this.STAIRS);
  }

  private holdPose() {
    const { data, DUCK, posing } = this;
    if (!posing) return;
    const f = DUCK.freeQpos;
    for (let i = 0; i < 7; i++) data.qpos[f + i] = posing.base[i];
    for (let k = 0; k < 14; k++) { data.qpos[DUCK.qpos[k]] = posing.q[k]; data.ctrl[k] = posing.q[k]; }
    for (let i = 0; i < data.qvel.length; i++) data.qvel[i] = 0;
    this.mj.mj_forward(this.model, data);
  }

  private async settle() {
    const was = this.switching;
    this.switching = true;
    try { for (let i = 0; i < 40; i++) await this.tick(); } finally { this.switching = was; }
  }

  private jointIds(): number[] {
    if (this.jointIdCache) return this.jointIdCache;
    const m = this.model;
    this.jointIdCache = this.DUCK.qpos.map((adr: number) => {
      for (let j = 0; j < m.njnt; j++) if (m.jnt_qposadr[j] === adr) return j;
      return -1;
    });
    return this.jointIdCache!;
  }

  private async run(session: any, cmd: any) {
    const { data, DUCK } = this;
    const f = DUCK.freeQpos;
    const q = [data.qpos[f+3], data.qpos[f+4], data.qpos[f+5], data.qpos[f+6]];
    const gyro = [data.sensordata[this.GYRO], data.sensordata[this.GYRO + 1], data.sensordata[this.GYRO + 2]];
    const jpos: number[] = [], jvel: number[] = [];
    for (let k = 0; k < 14; k++) { jpos.push(data.qpos[DUCK.qpos[k]]); jvel.push(data.qvel[DUCK.dof[k]]); }
    const obs = this.buildObs(gyro, this.projectedGravity(q), jpos, jvel, this.lastAction, this.command(cmd));
    const out = await session.run({ [this.inputName]: new this.ort.Tensor('float32', obs, [1, 61]) });
    this.lastAction = Array.from(out[session.outputNames[0]].data as Float32Array);
    return this.projectedGravity(q)[2] < -0.85;
  }

  private async tick() {
    if (this.posing) { this.holdPose(); return; }
    this.applyStairs();
    const { data, HOME } = this;
    let changed = false;
    if (this.skill) {
      const it = this.skill.intent;
      const elapsed = this.ticks - this.skill.t0;
      const u = it.kind === 'phase' ? (elapsed / this.C.tickHz) / it.period : (it.steps ? elapsed / it.steps : 0);
      const up = await this.run(this.skill.session, it.cmd(u));
      for (let k = 0; k < 14; k++) data.ctrl[k] = HOME[k] + this.lastAction[k];
      let done: boolean;
      if (it.kind === 'until') {
        if (!up) this.skill.tipped = true;
        done = (this.skill.tipped && up && elapsed >= it.minSteps) || elapsed >= it.steps;
      } else done = elapsed >= it.steps;
      if (done) { this.lockUntil = this.ticks + (it.lock || 0); this.skill = null; changed = true; }
    } else if (this.mode) {
      const it = this.mode.intent;
      const up = await this.run(this.mode.session, it.cmd(0));
      for (let k = 0; k < 14; k++) data.ctrl[k] = HOME[k] + this.lastAction[k];
      if (it.handBack && up && data.qpos[this.DUCK.freeQpos + 2] > 0.10 && this.ticks - this.mode.t0 > 40) {
        this.mode = null; changed = true;
      }
    } else if (this.intent) {
      const it = this.intent;
      await this.run(it.session || this.session, { vx: it.params.approach });
      const elapsed = (this.ticks - it.t0) / this.C.tickHz;
      const offset = this.poseAt(it.track, elapsed, HOME);
      for (let k = 0; k < 14; k++) {
        data.ctrl[k] = HOME[k] + this.lastAction[k] + (offset[k] - HOME[k]) * (it.blend ?? 1);
      }
      if (elapsed > it.track[it.track.length - 1].t + (it.tail ?? 0.6)) { this.intent = null; changed = true; }
    } else {
      let c: DriveCmd = { vx: this.cmd.vx, vyaw: this.cmd.vyaw };
      if (this.gotoPlan) {
        const r = this.gotoPlan.step(this.pose());
        this.gotoInfo.note = r.note;
        if (r.failed) { this.gotoPlan = null; this.gotoInfo = { state: 'failed', note: r.note }; c = { vx: 0, vyaw: 0 }; }
        else if (r.done) { this.gotoPlan = null; this.gotoInfo = { state: 'idle', note: 'done' }; c = { vx: 0, vyaw: 0 }; }
        else c = { vx: r.vx, vyaw: r.vyaw };
      } else if (this.playCmd) c = { ...this.playCmd };
      if (this.gate) c = this.gate(c);
      this.effective = c;
      await this.run(this.session, { vx: c.vx, vy: 0, vyaw: c.vyaw });
      for (let k = 0; k < 14; k++) data.ctrl[k] = HOME[k] + this.lastAction[k];
    }
    for (let s = 0; s < DECIMATION; s++) this.mj.mj_step(this.model, data);
    this.ticks++;
    if (changed) this.emit();
  }

  private frame = async (now: number) => {
    try {
      this.acc += Math.min(now - this.last, 100); this.last = now;
      const stepMs = 1000 / this.C.tickHz;
      if (!this.stepping && !this.switching) {
        this.stepping = true;
        try {
          let n = 0;
          while (this.acc >= stepMs && n < 4) { this.acc -= stepMs; await this.tick(); n++; }
        } finally { this.stepping = false; }
      }
      if (!this.switching) this.draw();
      if (this.ticks % 10 === 0) this.emit();
    } catch (err: any) {
      console.error('frame failed', err);
      this.note = 'A frame failed: ' + (err?.message || err);
      this.emit();
    }
    this.raf = requestAnimationFrame(this.frame);
  };

  private draw() {
    if (!this.renderer) return;
    const c = this.colours();
    let o: Overlay | null = null;
    try { o = this.overlay ? this.overlay(performance.now()) : null; } catch (err) { console.error('play overlay failed', err); }
    this.renderer.render(this.data, {
      bg: c.bg, grid: c.grid, root: this.DUCK.freeQpos, zoom: this.zoom, shiftX: 0,
      model: this.model, geomTypes: this.GEOM_TYPES, marks: o?.marks ?? null,
    });
    if (o?.ghost && this.renderer.renderGhost) this.renderer.renderGhost(o.ghost);
  }
}

