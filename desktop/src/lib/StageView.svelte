<script lang="ts">
  import { onMount } from 'svelte';
  import Icon from './Icon.svelte';
  import PlayControls from './PlayControls.svelte';
  import PoseHandles from './PoseHandles.svelte';
  import PlayModes from './PlayModes.svelte';
  import { app, bootStage, getStage, stopDuck, say } from './app.svelte';

  let canvas = $state<HTMLCanvasElement>();
  onMount(() => { if (canvas) bootStage(canvas); });

  const doing = $derived.by(() => {
    const s = app.status;
    const name = s.moveId ? getStage()?.moves().find(m => m.id === s.moveId)?.label : null;
    switch (s.activity) {
      case 'loading': return s.note || 'Loading…';
      case 'error': return 'The practice duck is not running';
      case 'posing': return 'Posing · drag a handle or use the sliders';
      case 'motion': return 'Playing your motion';
      case 'move': return name ? `${name}` : 'Doing a move';
      case 'mode': return name ?? 'Holding';
      default: return s.upright ? (s.speed > 0.03 ? 'Walking' : 'Standing') : 'On its side · Reset puts it back';
    }
  });

  function wheel(e: WheelEvent) {
    const s = getStage();
    if (!s) return;
    e.preventDefault();
    s.zoom = Math.min(Math.max(s.zoom * Math.exp(-e.deltaY * 0.0015), 0.45), 3.2);
  }

  function reset() {
    const s = getStage();
    if (!s?.ready) return;
    if (app.posing) return;
    s.reset();
    say('Back on its feet. A real duck cannot do that for itself.', 3000);
  }
</script>

<div class="stage card">
  <canvas bind:this={canvas} onwheel={wheel} aria-label="The practice duck, simulated"></canvas>

  <div class="top">
    <div class="doing chip" aria-live="polite">
      <span class="dot {app.status.activity === 'loading' || app.status.activity === 'error' ? 'offline' : app.status.activity === 'posing' ? 'training' : 'active'}"></span>
      {doing}
    </div>
    <div class="right">
      {#if app.tab === 'play'}
        <button class="btn yellow small" onclick={reset} disabled={!!app.posing || app.status.activity === 'loading'}
                title="Put the duck back on its feet">
          <Icon name="reset" /> Reset
        </button>
      {/if}
      <button class="stop" onclick={stopDuck} title="Stop (Esc or Space)" aria-label="Stop">
        <span class="square"></span>
      </button>
    </div>
  </div>

  {#if app.posing}<PoseHandles />{/if}

  {#if app.status.activity === 'error'}
    <div class="error card"><p>{app.status.note}</p></div>
  {/if}

  {#if app.tab === 'play' && !app.posing}<PlayControls />{/if}
  {#if app.tab === 'play' && !app.posing && canvas}<PlayModes {canvas} />{/if}

  {#if app.toast}
    <div class="toast" role="status">{app.toast}</div>
  {/if}

  <div class="readout mono" aria-hidden="true">
    {app.status.speed.toFixed(2)} m/s · {(app.status.height * 100).toFixed(1)} cm
  </div>
</div>

<style>
  .stage {
    position: relative; height: 100%; overflow: hidden;
    border: 2px solid var(--outline); border-radius: var(--radius-group);
    background:
      radial-gradient(120% 80% at 50% 0%, var(--stage-light) 0%, transparent 60%),
      var(--stage-deck);
  }
  canvas { position: absolute; inset: 0; width: 100%; height: 100%; display: block; touch-action: none; }
  .top {
    position: absolute; top: 14px; left: 14px; right: 14px;
    display: flex; justify-content: space-between; align-items: flex-start; gap: 12px;
    pointer-events: none;
  }
  .top > * { pointer-events: auto; }
  .doing { padding: 8px 14px; font-size: 14px; box-shadow: var(--shadow-soft); }
  .right { display: flex; align-items: center; gap: 12px; }
  /* THE STOP DISC. The only red in the app: white glyph, white ring, ink edge. */
  .stop {
    width: 56px; height: 56px; border-radius: 50%; cursor: pointer;
    background: var(--stop); border: 3px solid #fff;
    box-shadow: 0 0 0 2px var(--outline), var(--shadow-soft);
    display: grid; place-items: center;
  }
  .stop:active { transform: scale(0.95); }
  .square { width: 18px; height: 18px; background: #fff; border-radius: 3px; }
  .toast {
    position: absolute; left: 50%; bottom: 200px; transform: translateX(-50%);
    max-width: min(560px, 90%); padding: 10px 16px; border-radius: var(--radius-control);
    background: var(--surface-elevated); border: var(--edge); box-shadow: var(--shadow-soft);
    font-weight: 700; text-align: center;
  }
  .readout {
    position: absolute; left: 16px; bottom: 12px; color: var(--text-secondary);
    background: color-mix(in srgb, var(--surface-primary) 75%, transparent);
    padding: 2px 8px; border-radius: 8px;
  }
  .error { position: absolute; inset: auto 20% 45% 20%; padding: 16px; color: var(--critical); }
</style>
