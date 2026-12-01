<script lang="ts">
  import Icon from './Icon.svelte';
  import { app, getStage, go, persistMotions, say, stopPosing, type SavedMotion } from './app.svelte';
  import { download, intentFile, motionTrack, type Keyframe } from './poses';

  let order = $state<string[]>([]);
  let move = $state(0.8);
  let hold = $state(0.3);
  let name = $state('');

  const r = $derived(app.robot);
  const track = $derived(r ? motionTrack(r, app.poses, order, move, hold) : []);
  const end = $derived(track.length ? track[track.length - 1].t : 0);
  const poseName = (id: string) => app.poses.find(p => p.id === id)?.name ?? 'missing pose';

  function add(id: string) { order = [...order, id]; }
  function drop(i: number) { order = order.filter((_, j) => j !== i); }
  function shift(i: number, d: number) {
    const j = i + d; if (j < 0 || j >= order.length) return;
    const o = order.slice(); [o[i], o[j]] = [o[j], o[i]]; order = o;
  }

  async function run(frames: Keyframe[], label: string) {
    const s = getStage();
    if (!s?.ready) return;
    if (app.posing) stopPosing();
    const ok = await s.play(frames, 1);
    say(ok ? `Playing "${label}". It rides the standing policy, so deep leg poses come out shallower than you built them.`
           : 'The duck is busy. Try again when it has finished.', 6000);
  }

  function keep() {
    const n = name.trim() || `Motion ${app.motions.length + 1}`;
    app.motions.unshift({ id: crypto.randomUUID(), name: n, poses: order.slice(), move, hold, madeAt: Date.now() / 1000 });
    persistMotions();
    say(`Kept "${n}". It is in Moves now.`);
    order = []; name = '';
  }

  function exportMotion(m: { name: string; frames: Keyframe[]; poses: string[] }) {
    if (!r) return;
    const names = m.poses.map(poseName);
    download(`${m.name}.duckintent`, intentFile(r, m.frames, m.name,
      `Made from saved poses on the desktop: ${names.join(', ')}. Starts and ends standing.`)).then(t => t && say(t));
  }
  const framesOf = (m: SavedMotion) => m.frames ?? (r ? motionTrack(r, app.poses, m.poses, m.move, m.hold) : []);
  function remove(m: SavedMotion) { app.motions = app.motions.filter(x => x.id !== m.id); persistMotions(); }
</script>

<div class="body scroll">
  {#if !app.poses.length}
    <div class="card empty">
      <p>A motion is your poses in order, with time between them. Make a pose first.</p>
      <button class="btn primary small" onclick={() => go('studio', 'poses')}>Open Poses</button>
    </div>
  {:else}
    <h2 class="section-title">Your poses · click to add</h2>
    <div class="palette">
      {#each app.poses as p (p.id)}
        <button class="btn small plain" onclick={() => add(p.id)} title={p.about || p.name}><Icon name="plus" /> {p.name}</button>
      {/each}
    </div>

    <h2 class="section-title">This motion</h2>
    <div class="card build">
      <div class="timeline" aria-label="Timeline, {end.toFixed(1)} seconds">
        <div class="track"></div>
        {#each track as f, i}
          <span class="key" class:home={i === track.length - 1} style="left: {(f.t / Math.max(end, 0.1)) * 100}%"
                title="{f.t.toFixed(2)} s"></span>
        {/each}
        <span class="key start" style="left: 0%" title="standing, 0 s"></span>
      </div>
      <p class="small muted">Standing → {order.length ? order.map(poseName).join(' → ') : '…'} → standing · {end.toFixed(1)} s</p>

      {#if order.length}
        <ol class="steps">
          {#each order as id, i}
            <li>
              <span class="n">{i + 1}</span><strong>{poseName(id)}</strong>
              <span class="row-tools">
                <button class="btn small plain icon" aria-label="Earlier" onclick={() => shift(i, -1)} disabled={i === 0}>↑</button>
                <button class="btn small plain icon" aria-label="Later" onclick={() => shift(i, 1)} disabled={i === order.length - 1}>↓</button>
                <button class="btn small plain icon" aria-label="Remove" onclick={() => drop(i)}><Icon name="trash" /></button>
              </span>
            </li>
          {/each}
        </ol>
      {/if}

      <div class="timing">
        <label class="field"><span>Move between poses · {move.toFixed(1)} s</span>
          <input type="range" min="0.2" max="3" step="0.1" bind:value={move} /></label>
        <label class="field"><span>Hold each pose · {hold.toFixed(1)} s</span>
          <input type="range" min="0" max="3" step="0.1" bind:value={hold} /></label>
      </div>
      <label class="field"><span>Name</span><input type="text" bind:value={name} placeholder="Wave hello" /></label>
      <div class="actions">
        <button class="btn primary" disabled={!order.length} onclick={() => run(track, name || 'this motion')} title="Run on the practice duck"><Icon name="play" /> Run it</button>
        <button class="btn yellow" disabled={!order.length} onclick={keep}>Keep it</button>
        <button class="btn plain icon" disabled={!order.length} title="Save as a .duckintent file" aria-label="Export"
                onclick={() => exportMotion({ name: name || 'From poses', frames: track, poses: order })}><Icon name="download" /></button>
      </div>
    </div>
  {/if}

  {#if app.motions.length}
    <h2 class="section-title">Kept motions</h2>
    <div class="group card list">
      {#each app.motions as m (m.id)}
        <div class="row">
          <span class="txt"><strong>{m.name}</strong>
            <span class="small muted">{m.frames ? 'drafted in the chat' : m.poses.map(poseName).join(' → ')}</span></span>
          <span class="row-tools">
            <button class="btn small primary icon" aria-label="Play {m.name}" onclick={() => run(framesOf(m), m.name)}><Icon name="play" /></button>
            <button class="btn small plain icon" aria-label="Export {m.name}" onclick={() => exportMotion({ name: m.name, frames: framesOf(m), poses: m.poses })}><Icon name="download" /></button>
            <button class="btn small plain icon" aria-label="Delete {m.name}" onclick={() => remove(m)}><Icon name="trash" /></button>
          </span>
        </div>
      {/each}
    </div>
  {/if}
</div>

<style>
  .body { flex: 1; padding: 0 16px 24px; }
  .empty { padding: 16px; display: flex; flex-direction: column; gap: 12px; align-items: flex-start; }
  .palette { display: flex; flex-wrap: wrap; gap: 8px; }
  .build { padding: 16px; display: flex; flex-direction: column; gap: 14px; }
  .timeline { position: relative; height: 28px; margin: 4px 10px; }
  .track { position: absolute; left: 0; right: 0; top: 12px; height: 4px; border-radius: 2px; background: var(--separator); }
  .key { position: absolute; top: 6px; width: 16px; height: 16px; margin-left: -8px; border-radius: 4px; transform: rotate(45deg);
    background: var(--action-primary); border: 2px solid var(--outline); }
  .key.home, .key.start { background: var(--action-teal); }
  .steps { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 4px; }
  .steps li { display: flex; align-items: center; gap: 10px; padding: 6px 4px; border-bottom: 1px solid var(--separator); }
  .steps strong { flex: 1; font-family: var(--font-rounded); font-weight: 800; }
  .n { width: 24px; height: 24px; border-radius: 50%; background: var(--action-yellow); border: var(--edge);
    display: grid; place-items: center; font-size: 12px; font-weight: 900; color: var(--on-fill); }
  .timing { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }
  .actions { display: flex; flex-wrap: wrap; gap: 8px; }
  .list { overflow: hidden; }
  .row { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-bottom: 1px solid var(--separator); }
  .row:last-child { border-bottom: 0; }
  .txt { display: flex; flex-direction: column; gap: 2px; flex: 1; min-width: 0; }
  .txt strong { font-family: var(--font-rounded); font-weight: 900; }
  .row-tools { display: flex; gap: 4px; flex: none; }
  .row-tools .btn { width: 32px; }
</style>
