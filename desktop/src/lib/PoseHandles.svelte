<script lang="ts">
  // A handle on every joint, over the picture. Drag up to raise the angle:
  // half a degree a pixel, a tenth with Shift. The same feel as the iPhone's
  // JointHandleOverlay and the browser sim's handles.
  import { onMount } from 'svelte';
  import { app, getStage, setJoint, rememberPose } from './app.svelte';
  import { word } from './poses';

  const DEG = 180 / Math.PI;
  let anchors = $state<({ k: number; x: number; y: number } | null)[]>([]);
  let drag: { k: number; y: number; start: number } | null = null;

  onMount(() => {
    let raf = 0;
    const loop = () => { anchors = getStage()?.anchors() ?? []; raf = requestAnimationFrame(loop); };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  });

  function down(e: PointerEvent, k: number) {
    e.preventDefault();
    app.selectedJoint = k;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    rememberPose();
    drag = { k, y: e.clientY, start: app.posing![k] };
  }
  function move(e: PointerEvent, k: number) {
    if (!drag || drag.k !== k) return;
    const per = (e.shiftKey ? 0.1 : 0.5) / DEG;
    setJoint(k, drag.start + (drag.y - e.clientY) * per, false);
  }
  const end = () => { drag = null; };
  const names = $derived(app.robot?.names ?? []);
</script>

<div class="handles">
  {#each anchors as a, k}
    {#if a}
      <button class="h" class:on={k === app.selectedJoint} style="transform: translate({a.x}px, {a.y}px)"
              title="{word(names[k])}: drag up or down" aria-label="Select {word(names[k])}"
              onpointerdown={e => down(e, k)} onpointermove={e => move(e, k)} onpointerup={end} onpointercancel={end}>
      </button>
    {/if}
  {/each}
</div>

<style>
  .handles { position: absolute; inset: 0; pointer-events: none; }
  .h {
    position: absolute; left: -9px; top: -9px; width: 18px; height: 18px; padding: 0;
    border-radius: 50%; border: 2px solid var(--outline); background: var(--surface-elevated);
    pointer-events: auto; cursor: ns-resize; box-shadow: 0 2px 0 var(--outline);
  }
  .h:hover { background: var(--action-yellow); }
  .h.on { background: var(--action-primary); width: 24px; height: 24px; left: -12px; top: -12px; }
</style>
