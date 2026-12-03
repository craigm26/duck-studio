#!/usr/bin/env node
// Copy the practice duck in from duckbench, byte for byte, and pin it.
//
// WHY IT IS COPIED AND NOT WRITTEN HERE. The physics (MuJoCo wasm, the scene),
// the trained policies and the control loop all have one home: duckbench's
// site/. The iPhone app vendors the same files (scripts/make_phone_bench.sh),
// so a desktop duck built from a second copy would be a different duck.
//
// THE MANIFEST is the pin. `bench.lock.json` (committed) names every file and
// its sha256. This script refuses to finish if a copied file does not match
// the lock, unless run with --update, which rewrites the lock from what
// duckbench has now. A duckbench change therefore shows up as a one-file diff
// in this repo, reviewed, rather than as a silently different duck.
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const SOURCE = resolve(process.env.DUCKBENCH || join(process.env.HOME, 'projects/duckbench'), 'site');
const OUT = join(HERE, 'public/bench');
const LOCK = join(HERE, 'bench.lock.json');
const update = process.argv.includes('--update');

// Only what the desktop stage runs. Not the page (index.html, sim.js, studio.js):
// those are the old browser UI this app replaces.
const FILES = [
  'vendor/mujoco.js', 'vendor/mujoco.wasm',
  'vendor/ort/ort.wasm.min.mjs', 'vendor/ort/ort-wasm-simd-threaded.mjs', 'vendor/ort/ort-wasm-simd-threaded.wasm',
  'duckloop.mjs', 'render.js', 'intent.mjs', 'intents.js', 'stairs.js', 'gamepad.js', 'chat.mjs',
  'duckkit-constants.json',
  'scene.mjb', 'scene-rollers.mjb', 'duck-visual.bin', 'duck-visual-rollers.bin',
  'alpha_walking.onnx', 'BEST_roller.onnx', 'BEST_roller_crouch.onnx',
  'BEST_alpha_stand.onnx', 'BEST_alpha_sitstand.onnx',
  'ball_kick_left.onnx', 'ball_kick_right.onnx', 'alpha_ground_pick.onnx', 'roulade.onnx',
  'intent-stepup.json', 'intent-backroll.json', 'intent-lever.json', 'intent-wallflip.json',
  'intent-riser.json', 'intent-climb.json',
  // The play modes (duckbench docs/xr-control.md): the rules, the approach
  // controller, the reactions port, the headset input rules they share, and
  // the wiring itself. render.js imports play.mjs for floor picking.
  'play.mjs', 'approach.js', 'reacts.mjs', 'xrinput.mjs', 'playmodes.js',
];

const sha = buf => createHash('sha256').update(buf).digest('hex');
const lock = existsSync(LOCK) ? JSON.parse(readFileSync(LOCK, 'utf8')) : null;

if (!existsSync(SOURCE)) {
  if (lock && FILES.every(f => existsSync(join(OUT, f)))) {
    console.log('vendor_bench: no duckbench checkout; using the already-vendored files');
    process.exit(0);
  }
  console.error(`vendor_bench: no duckbench at ${SOURCE}. Set DUCKBENCH.`);
  process.exit(1);
}

rmSync(OUT, { recursive: true, force: true });
const files = {};
const bad = [];
for (const f of FILES) {
  const from = join(SOURCE, f);
  if (!existsSync(from)) { bad.push(`${f}: missing in duckbench`); continue; }
  const to = join(OUT, f);
  mkdirSync(dirname(to), { recursive: true });
  copyFileSync(from, to);
  files[f] = sha(readFileSync(to));
  if (!update && lock && lock.files[f] !== files[f]) bad.push(`${f}: digest differs from bench.lock.json`);
}

if (bad.length && !update) {
  console.error('vendor_bench: the duck in duckbench is not the pinned duck:\n  ' + bad.join('\n  '));
  console.error('Review the change, then run: node scripts/vendor_bench.mjs --update');
  process.exit(1);
}

if (update || !lock) {
  let commit = 'unknown';
  try { commit = execFileSync('git', ['-C', SOURCE, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(); } catch {}
  writeFileSync(LOCK, JSON.stringify({ format: 'duck-bench-lock/1', duckbench: commit, files }, null, 2) + '\n');
  console.log(`vendor_bench: lock written from duckbench ${commit.slice(0, 7)} (${FILES.length} files)`);
} else {
  console.log(`vendor_bench: ${FILES.length} files match bench.lock.json`);
}
