<script lang="ts">
  import Icon from './Icon.svelte';
  import { app, getStage, go, say } from './app.svelte';
  import { motionTrack } from './poses';
  import type { SavedMotion } from './app.svelte';

  const moves = $derived(app.status.activity === 'loading' ? [] : (getStage()?.moves() ?? []));
  const TINT: Record<string, string> = {
    kick_left: 'primary', kick_right: 'lavender', roulade: 'teal', ground_pick: 'yellow',
    sit: 'teal', stand: 'yellow', hold: 'lavender', back_roll: 'teal',
  };

  async function fire(id: string) {
    const s = getStage();
    if (!s?.ready) return;
    if (app.posing) { say('Finish posing first.'); return; }
    const ok = await s.fire(id);
    if (!ok && s.busy) say('The duck is busy. Try again when it has finished.', 2500);
  }

  async function play(m: SavedMotion) {
    const s = getStage();
    if (!s?.ready || !app.robot) return;
    const track = m.frames ?? motionTrack(app.robot, app.poses, m.poses, m.move, m.hold);
    const ok = await s.play(track, 1);
    say(ok ? `Playing "${m.name}". It rides the standing policy, so deep leg moves come out shallower.`
           : 'The duck is busy. Try again when it has finished.');
  }
</script>

<header class="head">
  <h1>Moves</h1>
  <p class="secondary">Press one and watch the practice duck. Every move is a trained policy or a keyframed track, not an animation.</p>
</header>

<div class="body scroll">
  <h2 class="section-title">Robot skills</h2>
  <div class="tiles">
    {#each moves as m}
      <button class="tile card" class:on={app.status.moveId === m.id} onclick={() => fire(m.id)}>
        <span class="badge {TINT[m.id] ?? 'teal'}"><kbd>{m.key.toUpperCase()}</kbd></span>
        <strong>{m.label}</strong>
        <span class="small muted">{m.about}</span>
      </button>
    {:else}
      <p class="muted">Loading the duck…</p>
    {/each}
  </div>

  <h2 class="section-title">Your motions</h2>
  {#if app.motions.length}
    <div class="group card list">
      {#each app.motions as m}
        <button class="row" onclick={() => play(m)}>
          <span class="glyph"><Icon name="play" size={16} /></span>
          <span class="txt"><strong>{m.name}</strong>
            <span class="small muted">{m.frames ? 'drafted in the chat' : `${m.poses.length} pose${m.poses.length === 1 ? '' : 's'}`}</span></span>
        </button>
      {/each}
    </div>
  {:else}
    <div class="empty card">
      <p>No motions yet. Make one from your poses in Studio.</p>
      <button class="btn primary small" onclick={() => go('studio', 'motions')}>Open Motions</button>
    </div>
  {/if}
</div>

<style>
  .head { padding: 22px 20px 6px; display: flex; flex-direction: column; gap: 6px; }
  .head h1 { font-size: 32px; }
  .body { flex: 1; padding: 0 16px 24px; }
  .tiles { display: grid; grid-template-columns: repeat(2, 1fr); gap: 10px; }
  .tile {
    display: flex; flex-direction: column; align-items: flex-start; gap: 6px; text-align: left;
    padding: 14px; cursor: pointer; border-radius: var(--radius-card); color: var(--text-primary);
  }
  .tile:hover { border-color: var(--outline); }
  .tile.on { background: var(--surface-interactive); border: 2px solid var(--outline); }
  .tile strong { font-family: var(--font-rounded); font-weight: 900; font-size: 16px; }
  .badge { width: 34px; height: 34px; border-radius: 10px; border: var(--edge); display: grid; place-items: center; color: var(--on-fill); }
  .badge.primary { background: var(--action-primary); } .badge.yellow { background: var(--action-yellow); }
  .badge.teal { background: var(--action-teal); } .badge.lavender { background: var(--action-lavender); }
  kbd { font-family: var(--font-rounded); font-weight: 900; font-size: 15px; }
  .list { overflow: hidden; }
  .row {
    display: flex; align-items: center; gap: 12px; padding: 12px 14px; width: 100%;
    border: 0; background: transparent; text-align: left; cursor: pointer; color: var(--text-primary);
    border-bottom: 1px solid var(--separator);
  }
  .row:last-child { border-bottom: 0; }
  .row:hover { background: var(--surface-interactive); }
  .glyph { width: 30px; height: 30px; border-radius: 50%; background: var(--action-primary); border: var(--edge);
    display: grid; place-items: center; color: var(--on-fill); }
  .txt { display: flex; flex-direction: column; }
  .txt strong { font-family: var(--font-rounded); font-weight: 800; }
  .empty { padding: 16px; display: flex; flex-direction: column; gap: 12px; align-items: flex-start; }
</style>
