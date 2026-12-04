<script lang="ts">
  import Icon from './Icon.svelte';
  import { app, getStage, say } from './app.svelte';
  import { setStick, heldKeys } from './input';

  // The face buttons, coloured as the iPhone pad colours them:
  // A orange, B lavender, X teal, Y yellow. Each is a move, with its key.
  const FACE = [
    { letter: 'Y', id: 'ground_pick', cls: 'yellow', pos: 'n' },
    { letter: 'X', id: 'roulade', cls: 'teal', pos: 'w' },
    { letter: 'B', id: 'kick_right', cls: 'lavender', pos: 'e' },
    { letter: 'A', id: 'kick_left', cls: 'primary', pos: 's' },
  ];
  const CHIPS = ['sit', 'stand', 'hold', 'back_roll'];

  const moves = $derived(app.status.activity === 'loading' ? [] : (getStage()?.moves() ?? []));
  const label = (id: string) => moves.find(m => m.id === id)?.label ?? id;
  const key = (id: string) => moves.find(m => m.id === id)?.key?.toUpperCase() ?? '';

  async function fire(id: string) {
    const s = getStage();
    if (!s?.ready) return;
    const ok = await s.fire(id);
    if (!ok && s.busy) say('The duck is busy. Try again when it has finished.', 2500);
  }

  // ── the stick ──
  let pad: HTMLDivElement;
  let knob = $state({ x: 0, y: 0 });
  let held = false;
  function move(e: PointerEvent) {
    if (!held) return;
    const r = pad.getBoundingClientRect();
    const cx = r.left + r.width / 2, cy = r.top + r.height / 2, R = r.width / 2 - 22;
    let dx = e.clientX - cx, dy = e.clientY - cy;
    const d = Math.hypot(dx, dy);
    if (d > R) { dx *= R / d; dy *= R / d; }
    knob = { x: dx, y: dy };
    setStick({ fwd: -dy / R, turn: -dx / R });
  }
  function down(e: PointerEvent) { held = true; pad.setPointerCapture(e.pointerId); move(e); }
  function up() { held = false; knob = { x: 0, y: 0 }; setStick(null); }

  async function skates() {
    const s = getStage();
    if (!s?.ready) return;
    await s.loadVariant(app.status.variant === 'legs' ? 'rollers' : 'legs');
  }

  let showKeys = $state(false);
  // Light the arrows while a key is held, so the keyboard is visible in the pad.
  let tick = $state(0);
  $effect(() => { const id = setInterval(() => tick++, 100); return () => clearInterval(id); });
  const on = (k: string) => tick >= 0 && heldKeys().has(k);
</script>

<div class="controls">
  <div class="stick-wrap">
    <div class="pad" bind:this={pad} onpointerdown={down} onpointermove={move} onpointerup={up} onpointercancel={up}
         role="slider" aria-label="Drive stick: forward, back and turn" aria-valuenow={0} tabindex="-1">
      <span class="arrow n" class:lit={on('w') || on('arrowup')}>W</span>
      <span class="arrow s" class:lit={on('s') || on('arrowdown')}>S</span>
      <span class="arrow w" class:lit={on('a') || on('arrowleft')}>A</span>
      <span class="arrow e" class:lit={on('d') || on('arrowright')}>D</span>
      <div class="knob" style="transform: translate({knob.x}px, {knob.y}px)"><span></span></div>
    </div>
    <span class="cap">Move · Turn</span>
  </div>

  <div class="middle">
    <div class="chips">
      {#each CHIPS.filter(id => moves.some(m => m.id === id)) as id}
        <button class="btn small plain" class:pressed={app.status.moveId === id} onclick={() => fire(id)}
                title="{label(id)} ({key(id)})">
          {label(id)} <kbd>{key(id)}</kbd>
        </button>
      {/each}
    </div>
    <div class="chips">
      <button class="btn small plain" onclick={skates} title="Swap legs for skates">
        <Icon name="skate" /> {app.status.variant === 'legs' ? 'Put skates on' : 'Take skates off'}
      </button>
      <button class="btn small plain" onclick={() => (showKeys = !showKeys)} aria-expanded={showKeys}>
        <Icon name="keyboard" /> Keys
      </button>
    </div>
    {#if showKeys}
      <p class="keys small">
        <b>W A S D</b> or arrows drive · <b>Esc</b> or <b>Space</b> stops ·
        {#each moves as m, i}<b>{m.key.toUpperCase()}</b> {m.label.toLowerCase()}{i < moves.length - 1 ? ' · ' : ''}{/each}
        · a gamepad's left stick drives too
      </p>
    {/if}
  </div>

  <div class="face" role="group" aria-label="Face buttons">
    {#each FACE as f}
      <button class="fb btn {f.cls} {f.pos}" class:pressed={app.status.moveId === f.id}
              onclick={() => fire(f.id)} title="{label(f.id)} ({key(f.id)})" aria-label="{f.letter}: {label(f.id)}">
        <span class="letter">{f.letter}</span>
        <span class="what">{label(f.id)}</span>
      </button>
    {/each}
  </div>
</div>

<style>
  .controls {
    position: absolute; left: 0; right: 0; bottom: 0;
    display: flex; align-items: flex-end; justify-content: space-between; gap: 16px;
    padding: 20px 24px 40px; pointer-events: none;
  }
  .controls > * { pointer-events: auto; }
  .stick-wrap { display: flex; flex-direction: column; align-items: center; gap: 6px; }
  .pad {
    position: relative; width: 150px; height: 150px; border-radius: 50%;
    background: var(--stick-pad); border: 2px solid var(--stick-pad-rim);
    box-shadow: var(--shadow-soft); display: grid; place-items: center; cursor: grab; touch-action: none;
  }
  .arrow {
    position: absolute; font-family: var(--font-rounded); font-weight: 900; font-size: 12px;
    color: var(--text-tertiary); width: 22px; height: 22px; display: grid; place-items: center; border-radius: 6px;
  }
  .arrow.lit { background: var(--action-primary); color: var(--on-fill); }
  .arrow.n { top: 8px; } .arrow.s { bottom: 8px; } .arrow.w { left: 8px; } .arrow.e { right: 8px; }
  /* The knob is the duck's eye: yellow ring, ink pupil, a catchlight. */
  .knob {
    width: 54px; height: 54px; border-radius: 50%;
    background: var(--action-yellow); border: 2px solid var(--outline);
    display: grid; place-items: center; box-shadow: 0 3px 0 var(--lip-action-yellow);
    transition: transform 40ms linear;
  }
  .knob span { width: 20px; height: 20px; border-radius: 50%; background: var(--on-fill);
    box-shadow: inset 5px -5px 0 -3px #fff; }
  .cap { font-family: var(--font-rounded); font-weight: 800; font-size: 12px; color: var(--text-secondary);
    background: var(--surface-primary); padding: 2px 10px; border-radius: 999px; border: 1px solid var(--separator); }
  .middle { display: flex; flex-direction: column; align-items: center; gap: 8px; flex: 1; min-width: 0; }
  .chips { display: flex; flex-wrap: wrap; gap: 8px; justify-content: center; }
  kbd { font-family: var(--font-rounded); font-size: 11px; font-weight: 900; padding: 0 5px; border-radius: 5px;
    border: 1.5px solid currentColor; opacity: 0.6; }
  .keys { background: var(--surface-elevated); border: var(--edge); border-radius: var(--radius-control);
    padding: 8px 12px; max-width: 560px; text-align: center; }
  .face { position: relative; width: 210px; height: 190px; flex: none; }
  .fb {
    position: absolute; width: 76px; height: 76px; border-radius: 50%; padding: 0;
    flex-direction: column; gap: 0; box-shadow: 0 4px 0 var(--lip);
  }
  .fb.pressed, .fb:active:not(:disabled) { transform: translateY(4px); }
  .fb.n { left: 67px; top: 0; } .fb.s { left: 67px; bottom: 4px; }
  .fb.w { left: 0; top: 55px; } .fb.e { right: 0; top: 55px; }
  .letter { font-size: 24px; font-weight: 900; line-height: 1; }
  .what { font-size: 10px; font-weight: 800; line-height: 1.1; max-width: 64px; white-space: normal; text-align: center; }
  @media (max-width: 1160px) {
    .controls { padding: 14px 16px 36px; gap: 10px; }
    .pad { width: 128px; height: 128px; }
    .knob { width: 46px; height: 46px; }
    .face { width: 176px; height: 162px; }
    .fb { width: 64px; height: 64px; }
    .fb.n { left: 56px; top: 0; } .fb.s { left: 56px; bottom: 2px; }
    .fb.w { left: 0; top: 48px; } .fb.e { right: 0; top: 48px; }
    .letter { font-size: 20px; }
    .what { font-size: 9px; max-width: 54px; }
  }
  @media (max-width: 760px) { .middle { display: none; } }
</style>
