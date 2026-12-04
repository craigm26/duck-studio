<script lang="ts">
  import Icon from './Icon.svelte';
  import PosesView from './PosesView.svelte';
  import MotionsView from './MotionsView.svelte';
  import ChatView from './ChatView.svelte';
  import SettingsView from './SettingsView.svelte';
  import { app, go, type StudioPage } from './app.svelte';

  const MAKE: { id: StudioPage; title: string; about: string; icon: string; tint: string }[] = [
    { id: 'poses', title: 'Poses', about: 'Pose the duck joint by joint and keep it by name.', icon: 'figure', tint: 'lavender' },
    { id: 'motions', title: 'Motions', about: 'String poses together, time them, run them.', icon: 'film', tint: 'yellow' },
    { id: 'chat', title: 'Draft with words', about: 'Ask for a motion or a pose. Your own key, or Ollama.', icon: 'bubble', tint: 'teal' },
  ];
  const TITLES: Record<string, string> = { poses: 'Poses', motions: 'Motions', chat: 'Draft with words', settings: 'Settings' };
</script>

{#if app.studio}
  <header class="nav">
    <button class="btn small plain" onclick={() => go('studio', null)}><Icon name="back" /> Studio</button>
    <h1>{TITLES[app.studio]}</h1>
  </header>
  <div class="page">
    {#if app.studio === 'poses'}<PosesView />
    {:else if app.studio === 'motions'}<MotionsView />
    {:else if app.studio === 'chat'}<ChatView />
    {:else}<SettingsView />{/if}
  </div>
{:else}
  <header class="head">
    <h1>Studio</h1>
    <p class="secondary">Make your own poses and motions on the practice duck. The files open in the iPhone app too.</p>
  </header>
  <div class="body scroll">
    <h2 class="section-title">Make</h2>
    <div class="group card list">
      {#each MAKE as m}
        <button class="row" onclick={() => go('studio', m.id)}>
          <span class="glyph {m.tint}"><Icon name={m.icon} size={18} /></span>
          <span class="txt"><strong>{m.title}</strong><span class="small secondary">{m.about}</span></span>
          <span class="chev"><Icon name="chevron" size={18} /></span>
        </button>
      {/each}
    </div>

    <h2 class="section-title">On the iPhone and Mac for now</h2>
    <div class="card later">
      <p class="small secondary">Training, evaluations, AR and live robot camera are in the iPhone and Mac app. Play modes and Talk run right here on the practice duck.</p>
    </div>

    <h2 class="section-title">App</h2>
    <div class="group card list">
      <button class="row" onclick={() => go('studio', 'settings')}>
        <span class="glyph plain"><Icon name="gear" size={18} /></span>
        <span class="txt"><strong>Settings</strong><span class="small secondary">Appearance, keys, about this build</span></span>
        <span class="chev"><Icon name="chevron" size={18} /></span>
      </button>
    </div>
  </div>
{/if}

<style>
  .head { padding: 22px 20px 6px; display: flex; flex-direction: column; gap: 6px; }
  .head h1 { font-size: 32px; }
  .nav { padding: 14px 16px 8px; display: flex; flex-direction: column; align-items: flex-start; gap: 10px; }
  .nav h1 { font-size: 28px; padding: 0 4px; }
  .page { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .body { flex: 1; padding: 0 16px 24px; }
  .list { overflow: hidden; }
  .row {
    display: flex; align-items: center; gap: 12px; padding: 12px 14px; width: 100%;
    border: 0; background: transparent; text-align: left; cursor: pointer; color: var(--text-primary);
    border-bottom: 1px solid var(--separator);
  }
  .row:last-child { border-bottom: 0; }
  .row:hover { background: var(--surface-interactive); }
  .glyph { width: 36px; height: 36px; border-radius: 10px; border: var(--edge); display: grid; place-items: center;
    color: var(--on-fill); flex: none; }
  .glyph.lavender { background: var(--action-lavender); } .glyph.yellow { background: var(--action-yellow); }
  .glyph.teal { background: var(--action-teal); } .glyph.plain { background: var(--surface-elevated); color: var(--text-primary); }
  .txt { display: flex; flex-direction: column; gap: 2px; flex: 1; min-width: 0; }
  .txt strong { font-family: var(--font-rounded); font-weight: 900; font-size: 16px; }
  .chev { color: var(--text-tertiary); }
  .later { padding: 14px 16px; }
</style>
