// Keyboard, on-screen stick and gamepad -> one drive command, sixty times a second.
//
// Whichever was touched last wins, the same order as the browser sim:
// a gamepad over the stick over the keyboard.
import { getStage, app, stopDuck } from './app.svelte';

const keys = new Set<string>();
let stick: { fwd: number; turn: number } | null = null;
let raf = 0;
const DEADZONE = 0.15;

const typing = (e: Event) => {
  const t = e.target as HTMLElement | null;
  return !!t && (/^(INPUT|SELECT|TEXTAREA)$/.test(t.tagName) || t.isContentEditable);
};

export function setStick(v: { fwd: number; turn: number } | null) { stick = v; }

function gamepad(): { fwd: number; turn: number } | null {
  const pads = navigator.getGamepads ? navigator.getGamepads() : [];
  for (const p of pads) {
    if (!p) continue;
    const dz = (v: number) => (Math.abs(v) < DEADZONE ? 0 : v);
    const fwd = -dz(p.axes[1] ?? 0), turn = -dz(p.axes[0] ?? 0);
    if (fwd || turn) return { fwd, turn };
  }
  return null;
}

function poll() {
  const s = getStage();
  if (s?.ready && !app.posing) {
    const pad = gamepad();
    let fwd = 0, turn = 0;
    if (pad) ({ fwd, turn } = pad);
    else if (stick) ({ fwd, turn } = stick);
    else {
      fwd = (keys.has('arrowup') || keys.has('w') ? 1 : 0) - (keys.has('arrowdown') || keys.has('s') ? 1 : 0);
      turn = (keys.has('arrowleft') || keys.has('a') ? 1 : 0) - (keys.has('arrowright') || keys.has('d') ? 1 : 0);
    }
    s.drive(fwd, turn);
  }
  raf = requestAnimationFrame(poll);
}

export function startInput(onMoveKey: (key: string) => void) {
  const down = (e: KeyboardEvent) => {
    if (typing(e) || e.metaKey || e.ctrlKey || e.altKey) return;
    const k = e.key.toLowerCase();
    if (k === 'escape' || k === ' ') {
      // Space on a focused button is that button's; Escape is always Stop.
      if (k === ' ' && (e.target as HTMLElement)?.closest('button, a, summary')) return;
      e.preventDefault(); stopDuck(); return;
    }
    if (['arrowup', 'arrowdown', 'arrowleft', 'arrowright', 'w', 'a', 's', 'd'].includes(k)) {
      if (k.startsWith('arrow')) e.preventDefault();
      keys.add(k); return;
    }
    if (!e.repeat) onMoveKey(k);
  };
  const up = (e: KeyboardEvent) => keys.delete(e.key.toLowerCase());
  const blur = () => keys.clear();
  addEventListener('keydown', down);
  addEventListener('keyup', up);
  addEventListener('blur', blur);
  raf = requestAnimationFrame(poll);
  return () => {
    removeEventListener('keydown', down); removeEventListener('keyup', up); removeEventListener('blur', blur);
    cancelAnimationFrame(raf);
  };
}

export const heldKeys = () => keys;
