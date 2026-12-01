<script lang="ts">
  import { onMount } from 'svelte';
  import Sidebar from './lib/Sidebar.svelte';
  import StageView from './lib/StageView.svelte';
  import MovesPanel from './lib/MovesPanel.svelte';
  import StudioPanel from './lib/StudioPanel.svelte';
  import { app, getStage, say } from './lib/app.svelte';
  import { startInput } from './lib/input';

  onMount(() => startInput(async key => {
    const s = getStage();
    if (!s?.ready || app.posing) return;
    const move = s.moves().find(m => m.key === key);
    if (!move) return;
    const ok = await s.fire(move.id);
    if (!ok && s.busy) say('The duck is busy. Try again when it has finished.', 2500);
  }));

  const panel = $derived(app.tab !== 'play');
</script>

<div class="shell" class:with-panel={panel}>
  <Sidebar />
  {#if panel}
    <section class="panel" aria-label={app.tab === 'moves' ? 'Moves' : 'Studio'}>
      {#if app.tab === 'moves'}<MovesPanel />{:else}<StudioPanel />{/if}
    </section>
  {/if}
  <main class="stage-col">
    <StageView />
  </main>
</div>

<style>
  .shell {
    display: grid;
    grid-template-columns: 232px 1fr;
    height: 100%;
    background: var(--background-primary);
  }
  .shell.with-panel { grid-template-columns: 232px minmax(360px, 420px) 1fr; }
  .panel {
    min-width: 0; height: 100%;
    background: var(--background-secondary);
    border-right: 1px solid var(--separator);
    display: flex; flex-direction: column;
  }
  .stage-col { min-width: 0; height: 100%; padding: 12px 12px 12px 0; }
  .shell.with-panel .stage-col { padding-left: 12px; }
  @media (max-width: 900px) {
    .shell, .shell.with-panel { grid-template-columns: 76px 1fr; }
    .shell.with-panel .stage-col { display: none; }
  }
</style>
