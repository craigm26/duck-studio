// The play modes on the practice duck: duckbench's own site/playmodes.js,
// vendored byte for byte, wired to this app's stage.
//
// NOTHING HERE DECIDES A RULE. Where the duck stops at the safe-area edge, how
// a lap is timed, when the duck reacts to a sentence, what every caption says:
// all of it is in the pinned files under ./bench/ (play.mjs, playmodes.js,
// approach.js, reacts.mjs), the same files the browser sim and duckbench's
// own checks run. This file is the `host` those modules ask for, built on
// engine/stage.ts, plus the state the Play panel draws.
/* eslint-disable @typescript-eslint/no-explicit-any */
import type { Stage, DriveCmd } from '../engine/stage';
import { app, getStage } from './app.svelte';
import { loadPoses } from './poses';

export interface PlayMode { id: string; label: string; flat: string }

/** What the Play panel draws. Every caption is kept, newest last. */
export const play = $state({
  ready: false,
  mode: 'drive',
  confirm: null as string | null,
  captions: [] as string[],
  level: 'whenSure',
  levels: [] as { id: string; words: string }[],
  examples: [] as string[],
  modes: [] as PlayMode[],
  reacting: null as { reaction: string; left: number } | null,
  canListen: false,
  listening: false,
});

let ctl: any = null;
let rules: any = null;
const CAPTION_LOG = 40;

/** The browser's speech recognition, only when it exists AND the page may use the microphone. */
function speech(): any {
  const w = window as any;
  const SR = w.SpeechRecognition || w.webkitSpeechRecognition;
  if (!SR) return null;
  const policy = (document as any).permissionsPolicy || (document as any).featurePolicy;
  if (policy?.allowsFeature && !policy.allowsFeature('microphone')) return null;
  return SR;
}

export function makeHost(s: Stage, chat: any, onCaption: (t: string) => void, onChange: () => void) {
  return {
    data: () => s.mjData(), model: () => s.mjModel(), duck: () => s.duck(),
    newData: () => s.newData(), forward: (d: any) => s.forward(d),
    home: () => s.home(), names: () => s.names(), ranges: () => s.ranges(),
    allNames: () => s.allNames(), allHome: () => s.allHome(),
    pose: () => s.pose(), quat: () => s.quat(), height: () => s.height(),
    cmd: () => s.driveCommand(), speed: () => s.speed(),
    doing: () => s.doing(),
    moves: () => s.moves(),
    request: (id: string) => { void s.fire(id); },
    playTrack: (frames: { t: number; pose: number[] }[]) => s.play(frames, 1),
    goto: (x: number, y: number, yaw: number, tol?: { pos: number; yaw: number }) => s.goto(x, y, yaw, tol),
    stopGoto: () => s.stopGoto(),
    gotoState: () => s.gotoState(),
    setDrive: (c: DriveCmd | null) => s.setDrive(c),
    placeBall: (x: number, y: number) => s.placeBall(x, y),
    ballPos: () => s.ballPos(),
    onCaption, onChange,
    // Only called when the person ticked the tiebreak box and set up a chat
    // provider under Studio > Chat (the same studio.chat.v1 settings).
    askChat: (settings: any, system: string, said: string) =>
      chat.ask(settings, system, [{ role: 'user', content: said }]),
    canListen: () => !!speech(),
    listen: (onPartial: (t: string) => void) => new Promise<string>((resolve, reject) => {
      const SR = speech();
      if (!SR) { reject(new Error('this browser has no speech recognition')); return; }
      const r = new SR();
      r.lang = navigator.language || 'en-US';
      r.interimResults = true;
      r.maxAlternatives = 1;
      let final = '';
      r.onresult = (e: any) => {
        let interim = '';
        for (let i = e.resultIndex; i < e.results.length; i++) {
          const t = e.results[i][0].transcript;
          if (e.results[i].isFinal) final += t; else interim += t;
        }
        if (interim) onPartial?.(interim.trim());
      };
      r.onerror = (e: any) => reject(new Error(e.error === 'not-allowed' ? 'the microphone was not allowed' : e.error));
      r.onend = () => resolve(final.trim());
      r.start();
    }),
  };
}

function refresh() {
  if (!ctl) return;
  if (play.mode !== ctl.mode) play.mode = ctl.mode;
  const c = ctl.confirmLabel();
  if (play.confirm !== c) play.confirm = c;
  if (play.level !== ctl.level) play.level = ctl.level;
  const r = ctl.reacting;
  if (JSON.stringify(r) !== JSON.stringify(play.reacting)) play.reacting = r;
}

/** Load the pinned play modules and hook them to the stage. Once. */
export async function bootPlay(canvas: HTMLCanvasElement) {
  if (ctl) return;
  const s = getStage();
  if (!s) return;
  const at = (f: string) => new URL('./bench/' + f, document.baseURI).href;
  const [pm, P, R, chat] = await Promise.all([
    import(/* @vite-ignore */ at('playmodes.js')),
    import(/* @vite-ignore */ at('play.mjs')),
    import(/* @vite-ignore */ at('reacts.mjs')),
    import(/* @vite-ignore */ at('chat.mjs')),
  ]);
  rules = P;
  const host = makeHost(s, chat, t => {
    play.captions = [...play.captions, t].slice(-CAPTION_LOG);
  }, refresh);
  ctl = pm.makePlay(host);
  s.gate = c => ctl.gate(c);
  s.overlay = now => {
    if (!s.ready) return { marks: null, ghost: null };
    ctl.update(now);
    refresh();
    return { marks: ctl.marks(), ghost: ctl.ghostData(now) };
  };
  ctl.attachCanvas(canvas, (x: number, y: number) => s.floorAt(x, y));
  // A hand pose kept by playmodes.js lands in the same studio.poses.v1 list the
  // Poses screen reads; this tells that screen to reload it.
  window.addEventListener('studio-poses-changed', () => { app.poses = loadPoses(); });
  play.modes = P.MODES.map((m: any) => ({ id: m.id, label: m.label, flat: m.flat }));
  play.levels = R.LEVELS.map((l: string) => ({ id: l, words: R.LEVEL_WORDS[l] }));
  play.examples = R.EXAMPLES.slice();
  play.canListen = host.canListen();
  play.ready = true;
  refresh();
}

export const modeHint = (id: string) => rules?.modeById(id)?.flat ?? '';
export const setMode = (id: string) => ctl?.setMode(id);
export const confirm = () => ctl?.confirm();
export const clear = () => ctl?.clear();
export const dropBall = () => ctl?.doAt(null);
export const planMotion = (frames: { t: number; pose: number[] }[], name: string) => ctl?.planMotion(frames, name);
export const hear = (text: string) => ctl?.hear(text);
export const setLevel = (l: string) => ctl?.setLevel(l);
export const setUseModel = (v: boolean) => ctl?.setUseModel(v);
export async function listenOnce() {
  if (!ctl || play.listening) return;
  play.listening = true;
  try { await ctl.listenOnce(); } finally { play.listening = false; }
}
