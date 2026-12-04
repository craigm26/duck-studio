<script lang="ts">
  import Icon from './Icon.svelte';
  import { app, go, type Tab } from './app.svelte';

  const tabs: { id: Tab; title: string; icon: string; hint: string }[] = [
    { id: 'play', title: 'Play', icon: 'gamecontroller', hint: 'Drive the duck' },
    { id: 'moves', title: 'Moves', icon: 'grid', hint: 'Skills and your motions' },
    { id: 'studio', title: 'Studio', icon: 'wand', hint: 'Make poses and motions' },
  ];

  const state = $derived.by(() => {
    const s = app.status;
    switch (s.activity) {
      case 'loading': return { dot: 'offline', word: 'Starting' };
      case 'error': return { dot: 'offline', word: 'Not running' };
      case 'posing': return { dot: 'training', word: 'Posing' };
      case 'driving': return s.speed > 0.03 ? { dot: 'active', word: 'Moving' } : { dot: 'idle', word: 'Ready' };
      default: return { dot: 'active', word: 'Moving' };
    }
  });
</script>

<nav class="side" aria-label="Main">
  <div class="brand">
    <img src="./icon-256.png" alt="" width="40" height="40" />
    <div class="words">
      <strong>Microduck</strong>
      <span>Studio</span>
    </div>
  </div>

  <ul>
    {#each tabs as t}
      <li>
        <button class="tab" class:on={app.tab === t.id} aria-current={app.tab === t.id ? 'page' : undefined}
                onclick={() => go(t.id, t.id === 'studio' ? app.studio : null)} title={t.hint}>
          <span class="glyph"><Icon name={t.icon} size={22} /></span>
          <span class="label">{t.title}</span>
        </button>
      </li>
    {/each}
  </ul>

  <div class="spacer"></div>

  <button class="tab settings-btn" class:on={app.tab === 'studio' && app.studio === 'settings'}
          onclick={() => go('studio', 'settings')} title="Appearance, empathy sidecar and keys">
    <span class="glyph"><Icon name="gear" size={20} /></span>
    <span class="label">Settings</span>
  </button>

  <div class="duck card" aria-live="polite">
    <span class="dot {state.dot}"></span>
    <div class="who">
      <strong>Practice duck</strong>
      <span>{state.word}{app.status.variant === 'rollers' ? ' · on skates' : ''}</span>
    </div>
  </div>
  <p class="real small muted">Independent app (not Pollen’s). Runs real physics locally.</p>
</nav>

<style>
  .side {
    display: flex; flex-direction: column; gap: 6px;
    padding: 18px 14px; height: 100%;
    background: var(--background-primary);
    border-right: 1px solid var(--separator);
  }
  .brand { display: flex; align-items: center; gap: 10px; padding: 0 6px 18px; }
  .brand img { border-radius: 11px; border: 2px solid var(--outline); }
  .words { display: flex; flex-direction: column; line-height: 1.05; }
  .words strong { font-family: var(--font-rounded); font-weight: 900; font-size: 18px; }
  .words span { font-family: var(--font-rounded); font-weight: 800; font-size: 14px; color: var(--brand-primary); }
  ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 6px; }
  .tab {
    width: 100%; display: flex; align-items: center; gap: 12px;
    padding: 10px 12px; border-radius: var(--radius-control);
    border: 2px solid transparent; background: transparent; cursor: pointer;
    font-family: var(--font-rounded); font-weight: 800; font-size: 16px; color: var(--text-secondary);
    text-align: left;
  }
  .tab:hover { background: var(--surface-interactive); color: var(--text-primary); }
  .tab.on {
    background: var(--action-teal); color: var(--on-fill); border-color: var(--outline);
    box-shadow: 0 3px 0 var(--lip-action-teal);
  }
  .glyph { display: grid; place-items: center; width: 26px; }
  .spacer { flex: 1; }
  .duck { display: flex; align-items: center; gap: 10px; padding: 12px 14px; border-radius: var(--radius-control); }
  .who { display: flex; flex-direction: column; line-height: 1.2; }
  .who strong { font-family: var(--font-rounded); font-weight: 900; font-size: 14px; }
  .who span { font-size: 13px; color: var(--text-secondary); }
  .real { padding: 4px 6px 0; }
  @media (max-width: 900px) {
    .words, .label, .who, .real { display: none; }
    .brand { justify-content: center; padding-inline: 0; }
    .tab { justify-content: center; padding-inline: 0; }
    .duck { justify-content: center; padding: 12px 0; }
  }
</style>
